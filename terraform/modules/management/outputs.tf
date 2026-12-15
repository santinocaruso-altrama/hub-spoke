output "log_analytics_workspace_id" {
  value = azurerm_log_analytics_workspace.this.id
}

output "logging_resource_group_id" {
  value = azurerm_resource_group.logging.id
}

output "hsm_resource_group_id" {
  value = azurerm_resource_group.hsm.id
}

output "hsm_access_identity_id" {
  value = azurerm_user_assigned_identity.hsm_access.id
}

output "hsm_access_identity_principal_id" {
  value = azurerm_user_assigned_identity.hsm_access.principal_id
}

output "managed_hsm_name" {
  value = var.create_managed_hsm ? azurerm_key_vault_managed_hardware_security_module.this[0].name : null
}

output "managed_hsm_uri" {
  value = var.create_managed_hsm ? azurerm_key_vault_managed_hardware_security_module.this[0].hsm_uri : null
}

output "backup_storage_account_name" {
  value = azurerm_storage_account.backup.name
}
