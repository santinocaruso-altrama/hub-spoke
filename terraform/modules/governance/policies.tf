# Azure Policy "[PSN POLICY]" (manuale §3.1.6, tabella policy).
# Le policy built-in sono cercate per display name: se Microsoft le rinomina,
# il plan fallisce subito con un errore chiaro invece di applicare qualcosa di diverso.

locals {
  # manuale: "[PSN POLICY] Not allowed resource types". Nel manuale è a livello Root,
  # qui è assegnata alla Landing Zone: a livello Root bloccherebbe anche le risorse
  # che il PSN deve creare nell'HUB (Firewall, App Gateway, Bastion, IP pubblici).
  not_allowed_resource_types = [
    "microsoft.network/publicipaddresses",
    "microsoft.network/publicipprefixes",
    "microsoft.network/internalpublicipaddresses",
    "microsoft.network/azurefirewalls",
    "microsoft.network/applicationgateways",
    "microsoft.network/expressroutegateways",
    "microsoft.classicnetwork/expressroutecrossconnections",
    "microsoft.network/expressroutecircuits",
    "microsoft.network/applicationgatewayavailablewafrulesets",
    "microsoft.network/bastionhosts",
    "microsoft.network/routetables",
  ]
}

# ------------------------------------------------------------------ built-in
data "azurerm_policy_definition" "allowed_locations" {
  display_name = "Allowed locations"
}

data "azurerm_policy_definition" "not_allowed_types" {
  display_name = "Not allowed resource types"
}

data "azurerm_policy_definition" "disk_cmk" {
  display_name = "OS and data disks should be encrypted with a customer-managed key"
}

data "azurerm_policy_definition" "aks_cmk" {
  display_name = "Both operating systems and data disks in Azure Kubernetes Service clusters should be encrypted by customer-managed keys"
}

data "azurerm_policy_definition" "waf_mode" {
  display_name = "Web Application Firewall (WAF) should use the specified mode for Application Gateway"
}

data "azurerm_policy_definition" "internet_via_firewall" {
  display_name = "All Internet traffic should be routed via your deployed Azure Firewall"
}

# ------------------------------------------------------------------ custom
resource "azurerm_policy_definition" "data_classification_tag" {
  name                = "psn-enforce-data-classification"
  policy_type         = "Custom"
  mode                = "Indexed"
  display_name        = "[PSN POLICY] Enforce Data Classification Tag"
  description         = "Le VM devono avere il tag DataClassification con valore Ordinary o Critical."
  management_group_id = azurerm_management_group.root.id

  policy_rule = jsonencode({
    if = {
      allOf = [
        { field = "type", equals = "Microsoft.Compute/virtualMachines" },
        { field = "tags['DataClassification']", notIn = ["Ordinary", "Critical"] },
      ]
    }
    then = { effect = "deny" }
  })
}

resource "azurerm_policy_definition" "nic_no_public_ip" {
  name                = "psn-nic-no-public-ip"
  policy_type         = "Custom"
  mode                = "Indexed"
  display_name        = "[PSN POLICY] Network interfaces should not have public IPs"
  description         = "Segnala le interfacce di rete con IP pubblico associato."
  management_group_id = azurerm_management_group.root.id

  policy_rule = jsonencode({
    if = {
      allOf = [
        { field = "type", equals = "Microsoft.Network/networkInterfaces" },
        {
          count = {
            field = "Microsoft.Network/networkInterfaces/ipconfigurations[*]"
            where = {
              field  = "Microsoft.Network/networkInterfaces/ipconfigurations[*].publicIpAddress.id"
              exists = true
            }
          }
          greater = 0
        },
      ]
    }
    then = { effect = "audit" }
  })
}

resource "azurerm_policy_definition" "subnet_route_table" {
  name                = "psn-subnet-route-table"
  policy_type         = "Custom"
  mode                = "All"
  display_name        = "[PSN POLICY] Subnets must have PSN Route Table"
  description         = "Nega subnet senza la route table predefinita dal PSN (nome rt-psn-*)."
  management_group_id = azurerm_management_group.root.id

  policy_rule = jsonencode({
    if = {
      anyOf = [
        {
          allOf = [
            { field = "type", equals = "Microsoft.Network/virtualNetworks/subnets" },
            { field = "Microsoft.Network/virtualNetworks/subnets/routeTable.id", notLike = "*/routeTables/rt-psn-*" },
          ]
        },
        {
          allOf = [
            { field = "type", equals = "Microsoft.Network/virtualNetworks" },
            {
              count = {
                field = "Microsoft.Network/virtualNetworks/subnets[*]"
                where = {
                  field   = "Microsoft.Network/virtualNetworks/subnets[*].routeTable.id"
                  notLike = "*/routeTables/rt-psn-*"
                }
              }
              greater = 0
            },
          ]
        },
      ]
    }
    then = { effect = "deny" }
  })
}

# --------------------------------------------------------- assegnazioni Root
resource "azurerm_management_group_policy_assignment" "allowed_locations" {
  name                 = "psn-allowed-loc"
  display_name         = "[PSN POLICY] Allowed PSN locations"
  management_group_id  = azurerm_management_group.root.id
  policy_definition_id = data.azurerm_policy_definition.allowed_locations.id

  parameters = jsonencode({
    listOfAllowedLocations = { value = [var.location] }
  })
}

resource "azurerm_management_group_policy_assignment" "data_classification" {
  name                 = "psn-data-class"
  display_name         = "[PSN POLICY] Enforce Data Classification Tag"
  management_group_id  = azurerm_management_group.root.id
  policy_definition_id = azurerm_policy_definition.data_classification_tag.id
}

resource "azurerm_management_group_policy_assignment" "nic_no_public_ip" {
  name                 = "psn-nic-no-pip"
  display_name         = "[PSN POLICY] Network interfaces should not have public IPs"
  management_group_id  = azurerm_management_group.root.id
  policy_definition_id = azurerm_policy_definition.nic_no_public_ip.id
}

resource "azurerm_management_group_policy_assignment" "internet_via_firewall" {
  name                 = "psn-inet-via-fw"
  display_name         = "[PSN POLICY] All Internet traffic should be routed via Azure Firewall"
  management_group_id  = azurerm_management_group.root.id
  policy_definition_id = data.azurerm_policy_definition.internet_via_firewall.id
}

# ------------------------------------------------ assegnazioni Landing Zone
resource "azurerm_management_group_policy_assignment" "not_allowed_types" {
  name                 = "psn-not-allowed"
  display_name         = "[PSN POLICY] Not allowed resource types"
  management_group_id  = azurerm_management_group.landingzone.id
  policy_definition_id = data.azurerm_policy_definition.not_allowed_types.id

  parameters = jsonencode({
    listOfResourceTypesNotAllowed = { value = local.not_allowed_resource_types }
  })
}

resource "azurerm_management_group_policy_assignment" "subnet_route_table" {
  name                 = "psn-subnet-rt"
  display_name         = "[PSN POLICY] Subnets must have PSN Route Table"
  management_group_id  = azurerm_management_group.landingzone.id
  policy_definition_id = azurerm_policy_definition.subnet_route_table.id
}

resource "azurerm_management_group_policy_assignment" "disk_cmk" {
  name                 = "psn-disk-cmk"
  display_name         = "[PSN POLICY] OS and data disks should be encrypted with a customer-managed key"
  management_group_id  = azurerm_management_group.landingzone.id
  policy_definition_id = data.azurerm_policy_definition.disk_cmk.id

  parameters = jsonencode({ effect = { value = "Deny" } })
}

resource "azurerm_management_group_policy_assignment" "aks_cmk" {
  name                 = "psn-aks-cmk"
  display_name         = "[PSN POLICY] AKS disks should be encrypted by customer-managed keys"
  management_group_id  = azurerm_management_group.landingzone.id
  policy_definition_id = data.azurerm_policy_definition.aks_cmk.id

  parameters = jsonencode({ effect = { value = "Deny" } })
}

# ------------------------------------------------ assegnazioni Connectivity
resource "azurerm_management_group_policy_assignment" "waf_mode" {
  name                 = "psn-waf-mode"
  display_name         = "[PSN POLICY] WAF should use Prevention mode for Application Gateway"
  management_group_id  = azurerm_management_group.connectivity.id
  policy_definition_id = data.azurerm_policy_definition.waf_mode.id

  parameters = jsonencode({
    modeRequirement = { value = "Prevention" }
    effect          = { value = "Audit" }
  })
}
