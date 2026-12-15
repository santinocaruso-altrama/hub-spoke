# Una subscription per ciascun ruolo del modello PSN (manuale §3.1.1):
#   Management   -> logging, Sentinel, backup, Managed HSM (gestita dal PSN)
#   Connectivity -> HUB: Firewall, Bastion, App Gateway, DNS (gestita dal PSN)
#   Landing Zone -> Spoke di workload (gestiti dalla PA)

provider "azurerm" {
  features {}
  subscription_id = var.subscription_ids.connectivity
}

provider "azurerm" {
  alias           = "management"
  subscription_id = var.subscription_ids.management
  features {}
}

provider "azurerm" {
  alias           = "connectivity"
  subscription_id = var.subscription_ids.connectivity
  features {}
}

provider "azurerm" {
  alias           = "spoke"
  subscription_id = var.subscription_ids.workload
  features {
    virtual_machine {
      # I dischi sono cifrati con chiave BYOK: non cancellarli insieme alla VM per errore.
      delete_os_disk_on_deletion = false
    }
  }
}

provider "azuread" {
  tenant_id = var.tenant_id
}
