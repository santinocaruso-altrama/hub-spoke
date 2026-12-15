output "management_groups" {
  value = module.governance.management_group_ids
}

output "site_public_ip" {
  description = "IP pubblico dell'Application Gateway: puntare qui il record DNS del sito."
  value       = module.connectivity.appgw_public_ip
}

output "firewall_private_ip" {
  value = module.connectivity.firewall_private_ip
}

output "dns_resolver_inbound_ip" {
  value = module.connectivity.dns_resolver_inbound_ip
}

output "managed_hsm" {
  description = "Dati per l'attivazione del Managed HSM e la concessione delle chiavi (playbook hsm-grant.yml)."
  value = {
    name                = module.management.managed_hsm_name
    uri                 = module.management.managed_hsm_uri
    access_identity_id  = module.management.hsm_access_identity_id
    access_principal_id = module.management.hsm_access_identity_principal_id
    key_configured      = var.cmk_key_id != null
  }
}

output "backup_storage_account" {
  value = module.management.backup_storage_account_name
}

output "groups" {
  value = module.identity.group_object_ids
}

# Letto da ansible/scripts/bastion-inventory.sh
output "ansible" {
  value = {
    bastion_tunneling      = var.bastion_tunneling_enabled
    bastion_name           = module.connectivity.bastion.name
    bastion_resource_group = module.connectivity.bastion.resource_group_name
    connectivity_sub       = var.subscription_ids.connectivity
    site_hostname          = var.site_hostname
    firewall_private_ip    = module.connectivity.firewall_private_ip
    appgw_subnet_prefix    = local.hub_subnets["snet-appgw"]
    bastion_subnet_prefix  = local.hub_subnets["AzureBastionSubnet"]
    mgmt_subnet_prefix     = local.workload_subnets["snet-mgmt"]
    web_vms                = module.spoke_workload.web_vms
  }
}

output "ansible_controller" {
  description = "Controller Ansible nello spoke (null se non abilitato): collegarsi con Bastion dal portale."
  value       = module.spoke_workload.ansible_controller
}
