# Gerarchia dei Management Group (manuale §3.1.1)
#
#   Tenant Root
#   └── <prefix>-root            (policy comuni: region, tag, NIC, Internet via FW)
#       ├── <prefix>-management  (PSN: logging, sicurezza, backup, KMS)
#       ├── <prefix>-connectivity(PSN: HUB networking)
#       └── <prefix>-landingzone (PA: workload)

resource "azurerm_management_group" "root" {
  name                       = "${var.prefix}-root"
  display_name               = "PSN Secure Public Cloud"
  parent_management_group_id = var.parent_id
}

resource "azurerm_management_group" "management" {
  name                       = "${var.prefix}-management"
  display_name               = "Management"
  parent_management_group_id = azurerm_management_group.root.id
}

resource "azurerm_management_group" "connectivity" {
  name                       = "${var.prefix}-connectivity"
  display_name               = "Connectivity"
  parent_management_group_id = azurerm_management_group.root.id
}

resource "azurerm_management_group" "landingzone" {
  name                       = "${var.prefix}-landingzone"
  display_name               = "Landing Zone"
  parent_management_group_id = azurerm_management_group.root.id
}

resource "azurerm_management_group_subscription_association" "management" {
  management_group_id = azurerm_management_group.management.id
  subscription_id     = "/subscriptions/${var.subscription_ids.management}"
}

resource "azurerm_management_group_subscription_association" "connectivity" {
  management_group_id = azurerm_management_group.connectivity.id
  subscription_id     = "/subscriptions/${var.subscription_ids.connectivity}"
}

resource "azurerm_management_group_subscription_association" "workload" {
  management_group_id = azurerm_management_group.landingzone.id
  subscription_id     = "/subscriptions/${var.subscription_ids.workload}"
}
