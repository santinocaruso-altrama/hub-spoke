# Workload del piccolo sito: VM Linux senza IP pubblico, disco cifrato con
# chiave BYOK Thales tramite Disk Encryption Set (manuale §3.4.1).
# Esposta solo da App Gateway (WAF) -> Firewall -> VM; gestita via Bastion.

locals {
  wl          = var.workload
  wl_enabled  = local.wl.enabled
  web_subnet  = one([for s in azurerm_virtual_network.spoke.subnet : s.id if s.name == "snet-web"])
  vm_count    = local.wl_enabled ? length(local.wl.vm_ips) : 0
  nsg_web_key = contains(keys(var.subnets), "snet-web") ? "snet-web" : null
}

resource "azurerm_resource_group" "workload" {
  count = local.wl_enabled ? 1 : 0

  name     = "rg-${var.name}-workload"
  location = var.location
  tags     = var.tags
}

# NSG della subnet web: solo App Gateway (HTTP) e Bastion (SSH).
resource "azurerm_network_security_rule" "web_from_appgw" {
  count = local.wl_enabled && local.nsg_web_key != null ? 1 : 0

  name                        = "allow-appgw-http"
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = local.wl.appgw_subnet_prefix
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_ranges     = ["80", "443"]
  resource_group_name         = azurerm_resource_group.network.name
  network_security_group_name = azurerm_network_security_group.this[local.nsg_web_key].name
}

resource "azurerm_network_security_rule" "ssh_from_bastion" {
  count = local.wl_enabled && local.nsg_web_key != null ? 1 : 0

  name                        = "allow-bastion-ssh"
  priority                    = 110
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = local.wl.bastion_prefix
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "22"
  resource_group_name         = azurerm_resource_group.network.name
  network_security_group_name = azurerm_network_security_group.this[local.nsg_web_key].name
}

resource "azurerm_network_security_rule" "deny_vnet_inbound" {
  count = local.wl_enabled && local.nsg_web_key != null ? 1 : 0

  name                        = "deny-other-vnet-inbound"
  priority                    = 4000
  direction                   = "Inbound"
  access                      = "Deny"
  protocol                    = "*"
  source_address_prefix       = "VirtualNetwork"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "*"
  resource_group_name         = azurerm_resource_group.network.name
  network_security_group_name = azurerm_network_security_group.this[local.nsg_web_key].name
}

# ------------------------------------------------------- Disk Encryption Set
# Usa la Managed Identity "id-<prefix>-hsm-access" del RG Managed-HSM, a cui il
# PSN assegna il ruolo "Managed HSM Crypto Service Encryption User" sulle chiavi
# (playbook ansible/playbooks/hsm-grant.yml).
resource "azurerm_disk_encryption_set" "this" {
  count = local.wl_enabled ? 1 : 0

  name                = "des-${var.name}-${lower(local.wl.data_classification)}"
  resource_group_name = azurerm_resource_group.workload[0].name
  location            = var.location
  key_vault_key_id    = local.wl.cmk_key_id
  encryption_type     = local.wl.data_classification == "Critical" ? "ConfidentialVmEncryptedWithCustomerKey" : "EncryptionAtRestWithCustomerKey"
  tags                = var.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [local.wl.cmk_identity_id]
  }
}

# ------------------------------------------------------------------- VM web
resource "azurerm_network_interface" "web" {
  count = local.vm_count

  name                = "nic-${var.name}-vm${format("%02d", count.index + 1)}"
  location            = var.location
  resource_group_name = azurerm_resource_group.workload[0].name
  tags                = var.tags

  ip_configuration {
    name                          = "ipconfig"
    subnet_id                     = local.web_subnet
    private_ip_address_allocation = "Static"
    private_ip_address            = local.wl.vm_ips[count.index]
  }
}

resource "azurerm_linux_virtual_machine" "web" {
  count = local.vm_count

  name                            = "vm-${var.name}-${format("%02d", count.index + 1)}"
  location                        = var.location
  resource_group_name             = azurerm_resource_group.workload[0].name
  size                            = local.wl.vm_size
  admin_username                  = local.wl.admin_username
  disable_password_authentication = true
  network_interface_ids           = [azurerm_network_interface.web[count.index].id]
  zone                            = tostring((count.index % 3) + 1)
  encryption_at_host_enabled      = false
  secure_boot_enabled             = true
  vtpm_enabled                    = true

  admin_ssh_key {
    username   = local.wl.admin_username
    public_key = local.wl.ssh_public_key
  }

  os_disk {
    name                   = "osdisk-${var.name}-vm${format("%02d", count.index + 1)}"
    caching                = "ReadWrite"
    storage_account_type   = "Premium_LRS"
    disk_size_gb           = 64 # P6
    disk_encryption_set_id = azurerm_disk_encryption_set.this[0].id
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  identity {
    type = "SystemAssigned"
  }

  boot_diagnostics {}

  # Tag richiesti: DataClassification (policy PSN), role/backup per Ansible e
  # per le rules dinamiche dei VM Group Commvault (manuale §3.3.5).
  tags = merge(var.tags, {
    DataClassification = local.wl.data_classification
    role               = "web"
    backup             = "30gg"
  })
}

resource "azurerm_virtual_machine_extension" "ama" {
  count = local.vm_count

  name                       = "AzureMonitorLinuxAgent"
  virtual_machine_id         = azurerm_linux_virtual_machine.web[count.index].id
  publisher                  = "Microsoft.Azure.Monitor"
  type                       = "AzureMonitorLinuxAgent"
  type_handler_version       = "1.0"
  auto_upgrade_minor_version = true
  automatic_upgrade_enabled  = true
  tags                       = var.tags
}

# Syslog delle VM nel workspace di sicurezza (Sentinel).
resource "azurerm_monitor_data_collection_rule" "syslog" {
  count = local.wl_enabled ? 1 : 0

  name                = "dcr-${var.name}-syslog"
  location            = var.location
  resource_group_name = azurerm_resource_group.workload[0].name
  tags                = var.tags

  destinations {
    log_analytics {
      name                  = "law"
      workspace_resource_id = var.log_analytics_workspace_id
    }
  }

  data_flow {
    streams      = ["Microsoft-Syslog"]
    destinations = ["law"]
  }

  data_sources {
    syslog {
      name           = "syslog"
      streams        = ["Microsoft-Syslog"]
      facility_names = ["auth", "authpriv", "daemon", "kern", "syslog"]
      log_levels     = ["Warning", "Error", "Critical", "Alert", "Emergency"]
    }
  }
}

resource "azurerm_monitor_data_collection_rule_association" "syslog" {
  count = local.vm_count

  name                    = "dcra-syslog"
  target_resource_id      = azurerm_linux_virtual_machine.web[count.index].id
  data_collection_rule_id = azurerm_monitor_data_collection_rule.syslog[0].id
}
