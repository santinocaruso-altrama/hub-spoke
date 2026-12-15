terraform {
  required_version = ">= 1.9"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.40"
    }
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }

  # Stato remoto consigliato: Storage Account nella subscription Management.
  # Decommentare e compilare dopo il bootstrap (vedi README, "Stato Terraform").
  # backend "azurerm" {
  #   resource_group_name  = "rg-psn-tfstate"
  #   storage_account_name = "stpsntfstate<suffisso>"
  #   container_name       = "tfstate"
  #   key                  = "psn-spc-azure.tfstate"
  #   use_azuread_auth     = true
  # }
}
