# Subscription Management (gestita dal PSN): logging + Sentinel, KMS, backup.

data "azurerm_client_config" "current" {}

resource "random_string" "suffix" {
  length  = 6
  upper   = false
  special = false
}

# ---------------------------------------------------------------- Logging/SIEM
resource "azurerm_resource_group" "logging" {
  name     = "rg-${var.prefix}-logging"
  location = var.location
  tags     = var.tags
}

resource "azurerm_log_analytics_workspace" "this" {
  name                = "log-${var.prefix}-security"
  location            = var.location
  resource_group_name = azurerm_resource_group.logging.name
  sku                 = "PerGB2018"
  retention_in_days   = var.log_retention_days
  tags                = var.tags
}

# Microsoft Sentinel (manuale §3.1.9): SIEM/SOAR della postura di sicurezza PSN.
resource "azurerm_sentinel_log_analytics_workspace_onboarding" "this" {
  workspace_id = azurerm_log_analytics_workspace.this.id
}

# --------------------------------------------------------------------- KMS
# Resource group "Managed-HSM" con nome fisso, come da manuale §3.4.
resource "azurerm_resource_group" "hsm" {
  name     = "Managed-HSM"
  location = var.location
  tags     = var.tags
}

# Managed Identity che accede alle chiavi per conto dei workload (manuale §3.4).
# I Disk Encryption Set degli spoke usano questa identità.
resource "azurerm_user_assigned_identity" "hsm_access" {
  name                = "id-${var.prefix}-hsm-access"
  location            = var.location
  resource_group_name = azurerm_resource_group.hsm.name
  tags                = var.tags
}

# Dopo la creazione l'HSM è in stato "provisioned": va attivato scaricando il
# security domain (quorum di chiavi RSA del PSN). Le chiavi arrivano poi via
# BYOK dalla piattaforma Thales CipherTrust on-premises. Vedi README.
resource "azurerm_key_vault_managed_hardware_security_module" "this" {
  count = var.create_managed_hsm ? 1 : 0

  name                          = "hsm-${var.prefix}-${random_string.suffix.result}"
  resource_group_name           = azurerm_resource_group.hsm.name
  location                      = var.location
  sku_name                      = "Standard_B1"
  tenant_id                     = var.tenant_id
  admin_object_ids              = length(var.managed_hsm_admin_ids) > 0 ? var.managed_hsm_admin_ids : [data.azurerm_client_config.current.object_id]
  purge_protection_enabled      = true
  soft_delete_retention_days    = var.managed_hsm_soft_delete
  public_network_access_enabled = false

  network_acls {
    bypass         = "AzureServices"
    default_action = "Deny"
  }

  tags = var.tags
}

resource "azurerm_monitor_diagnostic_setting" "hsm" {
  count = var.create_managed_hsm ? 1 : 0

  name                       = "diag-to-law"
  target_resource_id         = azurerm_key_vault_managed_hardware_security_module.this[0].id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.this.id

  enabled_log {
    category_group = "audit"
  }
}

# ------------------------------------------------------------------ Backup
# Cloud library di Commvault (manuale §3.3.3): Storage Account nel RG di backup,
# raggiungibile solo via private endpoint. Il VSA/Media Agent viene installato
# dal PSN in fase di onboarding (fuori dallo scopo di questo codice).
resource "azurerm_resource_group" "backup" {
  name     = "rg-${var.prefix}-backup"
  location = var.location
  tags     = var.tags
}

resource "azurerm_storage_account" "backup" {
  name                              = "st${var.prefix}bkp${random_string.suffix.result}"
  resource_group_name               = azurerm_resource_group.backup.name
  location                          = var.location
  account_tier                      = "Standard"
  account_replication_type          = "LRS"
  access_tier                       = "Cool"
  min_tls_version                   = "TLS1_2"
  public_network_access_enabled     = false
  allow_nested_items_to_be_public   = false
  shared_access_key_enabled         = true # richiesto dalla cloud library Commvault
  infrastructure_encryption_enabled = true

  blob_properties {
    delete_retention_policy {
      days = 30
    }
    container_delete_retention_policy {
      days = 30
    }
  }

  tags = var.tags
}

resource "azurerm_storage_container" "commvault" {
  name                  = "commvault"
  storage_account_id    = azurerm_storage_account.backup.id
  container_access_type = "private"
}

resource "azurerm_private_endpoint" "backup_blob" {
  name                = "pe-${azurerm_storage_account.backup.name}-blob"
  location            = var.location
  resource_group_name = azurerm_resource_group.backup.name
  subnet_id           = var.backup_private_endpoint

  private_service_connection {
    name                           = "blob"
    private_connection_resource_id = azurerm_storage_account.backup.id
    subresource_names              = ["blob"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "default"
    private_dns_zone_ids = [var.blob_private_dns_zone_id]
  }

  tags = var.tags
}

resource "azurerm_monitor_diagnostic_setting" "backup_blob" {
  name                       = "diag-to-law"
  target_resource_id         = "${azurerm_storage_account.backup.id}/blobServices/default"
  log_analytics_workspace_id = azurerm_log_analytics_workspace.this.id

  enabled_log {
    category_group = "audit"
  }
}
