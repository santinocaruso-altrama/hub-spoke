locals {
  # Piano di indirizzamento HUB (/22 di default). AzureFirewallSubnet e
  # GatewaySubnet a /26 come raccomanda l'architettura hub-spoke di Microsoft.
  hub_subnets = {
    AzureFirewallSubnet = cidrsubnet(var.hub_address_space, 4, 0)  # 10.0.0.0/26
    AzureBastionSubnet  = cidrsubnet(var.hub_address_space, 4, 1)  # 10.0.0.64/26
    GatewaySubnet       = cidrsubnet(var.hub_address_space, 4, 2)  # 10.0.0.128/26
    snet-dns-inbound    = cidrsubnet(var.hub_address_space, 6, 12) # 10.0.0.192/28
    snet-dns-outbound   = cidrsubnet(var.hub_address_space, 6, 13) # 10.0.0.208/28
    snet-appgw          = cidrsubnet(var.hub_address_space, 2, 1)  # 10.0.1.0/24
  }

  workload_subnets = {
    snet-web  = cidrsubnet(var.workload_address_space, 2, 0) # 10.1.0.0/24
    snet-data = cidrsubnet(var.workload_address_space, 2, 1) # 10.1.1.0/24
    snet-pe   = cidrsubnet(var.workload_address_space, 2, 2) # 10.1.2.0/24
    snet-mgmt = cidrsubnet(var.workload_address_space, 2, 3) # 10.1.3.0/24 controller Ansible
  }

  management_subnets = {
    snet-backup = cidrsubnet(var.management_address_space, 2, 0) # 10.0.8.0/26
    snet-pe     = cidrsubnet(var.management_address_space, 2, 1) # 10.0.8.64/26
  }

  # IP statici delle VM web: noti in anticipo, così App Gateway e regole
  # firewall non dipendono dalla creazione delle VM.
  web_vm_ips = [for i in range(var.web_vm.count) : cidrhost(local.workload_subnets["snet-web"], 10 + i)]

  controller_ip = cidrhost(local.workload_subnets["snet-mgmt"], 10)

  spoke_prefixes = [var.workload_address_space, var.management_address_space]
}

# ------------------------------------------------------------------ Governance
module "governance" {
  source = "./modules/governance"

  prefix           = var.prefix
  location         = var.location
  parent_id        = var.root_management_group_parent_id
  subscription_ids = var.subscription_ids
}

# ------------------------------------------------------------------ Management
module "management" {
  source    = "./modules/management"
  providers = { azurerm = azurerm.management }

  prefix                   = var.prefix
  location                 = var.location
  tags                     = var.tags
  tenant_id                = var.tenant_id
  log_retention_days       = var.log_retention_days
  create_managed_hsm       = var.create_managed_hsm
  managed_hsm_admin_ids    = var.managed_hsm_admin_object_ids
  managed_hsm_soft_delete  = var.managed_hsm_soft_delete_days
  backup_private_endpoint  = module.spoke_management.subnet_ids["snet-pe"]
  blob_private_dns_zone_id = module.connectivity.blob_private_dns_zone_id
}

# ---------------------------------------------------------------- Connectivity
module "connectivity" {
  source    = "./modules/connectivity"
  providers = { azurerm = azurerm.connectivity }

  prefix                     = var.prefix
  location                   = var.location
  tags                       = var.tags
  hub_address_space          = var.hub_address_space
  hub_subnets                = local.hub_subnets
  spoke_prefixes             = local.spoke_prefixes
  onprem_address_prefixes    = var.onprem_address_prefixes
  dns_forwarding_rules       = var.dns_forwarding_rules
  log_analytics_workspace_id = module.management.log_analytics_workspace_id
  web_backend_ips            = local.web_vm_ips
  workload_subnets           = local.workload_subnets
  appgw_ssl_certificate      = var.appgw_ssl_certificate
  site_hostname              = var.site_hostname
  bastion_sku                = var.bastion_sku
  bastion_tunneling_enabled  = var.bastion_tunneling_enabled
  controller_git_fqdns       = var.ansible_controller.enabled ? var.ansible_controller.git_fqdns : []
}

# ------------------------------------------------------- Spoke Management (PSN)
module "spoke_management" {
  source = "./modules/spoke"
  providers = {
    azurerm     = azurerm.management
    azurerm.hub = azurerm.connectivity
  }

  name                       = "${var.prefix}-mgmt"
  location                   = var.location
  tags                       = var.tags
  address_space              = var.management_address_space
  subnets                    = local.management_subnets
  hub                        = module.connectivity.hub
  firewall_private_ip        = module.connectivity.firewall_private_ip
  not_allowed_assignment_id  = null
  private_dns_zones          = []
  log_analytics_workspace_id = module.management.log_analytics_workspace_id
}

# ------------------------------------------------------ Spoke Workload (PA)
module "spoke_workload" {
  source = "./modules/spoke"
  providers = {
    azurerm     = azurerm.spoke
    azurerm.hub = azurerm.connectivity
  }

  name                       = "${var.prefix}-web"
  location                   = var.location
  tags                       = var.tags
  address_space              = var.workload_address_space
  subnets                    = local.workload_subnets
  hub                        = module.connectivity.hub
  firewall_private_ip        = module.connectivity.firewall_private_ip
  not_allowed_assignment_id  = module.governance.not_allowed_resource_types_assignment_id
  private_dns_zones          = var.workload_private_dns_zones
  log_analytics_workspace_id = module.management.log_analytics_workspace_id

  workload = {
    enabled             = var.cmk_key_id != null && var.web_vm.count > 0
    cmk_key_id          = var.cmk_key_id
    cmk_identity_id     = module.management.hsm_access_identity_id
    vm_ips              = local.web_vm_ips
    vm_size             = var.web_vm.size
    admin_username      = var.web_vm.admin_username
    ssh_public_key      = var.web_vm.count > 0 ? file(pathexpand(var.web_vm.ssh_public_key_path)) : ""
    data_classification = var.web_vm.data_classification
    appgw_subnet_prefix = local.hub_subnets["snet-appgw"]
    bastion_prefix      = local.hub_subnets["AzureBastionSubnet"]
    site_hostname       = var.site_hostname
    controller = {
      enabled = var.ansible_controller.enabled
      size    = var.ansible_controller.size
      ip      = local.controller_ip
    }
  }
}

# ------------------------------------------------------------------ Identity
module "identity" {
  source    = "./modules/identity"
  providers = { azurerm = azurerm.connectivity }

  prefix                        = var.prefix
  root_management_group_id      = module.governance.root_management_group_id
  subscription_ids              = var.subscription_ids
  managed_hsm_resource_group_id = module.management.hsm_resource_group_id
  pa_firewall_policy_id         = module.connectivity.pa_firewall_policy_id
  sentinel_resource_group_id    = module.management.logging_resource_group_id
}
