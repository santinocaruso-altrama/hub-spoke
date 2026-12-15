# Gruppi e ruoli del manuale §3.1.4 (Tabella 3: Ruoli).
# Le utenze di emergenza (Global Admin, Managed HSM Administrator) sono
# create e custodite dal PSN fuori da Terraform (manuale §3.1.2).

terraform {
  required_providers {
    azuread = {
      source = "hashicorp/azuread"
    }
    azurerm = {
      source = "hashicorp/azurerm"
    }
  }
}

locals {
  sub = { for k, v in var.subscription_ids : k => "/subscriptions/${v}" }

  groups = {
    pa_user_admin = { name = "grp-${var.prefix}-pa-user-admin", desc = "PA: crea e gestisce le utenze cloud native", role = true }
    pa_spoke      = { name = "grp-${var.prefix}-pa-spoke", desc = "PA: gestione workload negli spoke", role = false }
    pa_hsm_reader = { name = "grp-${var.prefix}-pa-hsm-reader", desc = "PA: lettura Managed HSM", role = false }
    pa_fw_policy  = { name = "grp-${var.prefix}-pa-fw-policy", desc = "PA: regole della firewall policy figlia", role = false }
    pa_hub_reader = { name = "grp-${var.prefix}-pa-hub-reader", desc = "PA: lettura risorse HUB", role = false }
    psn_ops       = { name = "grp-${var.prefix}-psn-ops", desc = "PSN: gestione HUB e Management", role = false }
    psn_soc_admin = { name = "grp-${var.prefix}-psn-soc-admin", desc = "PSN: figura apicale SOC", role = false }
    psn_soc       = { name = "grp-${var.prefix}-psn-soc", desc = "PSN: operatori SOC (Sentinel)", role = false }
  }
}

data "azuread_client_config" "current" {}

resource "azuread_group" "this" {
  for_each = local.groups

  display_name       = each.value.name
  description        = each.value.desc
  security_enabled   = true
  assignable_to_role = each.value.role
  owners             = [data.azuread_client_config.current.object_id]
}

# ------------------------------------------------------- Ruolo di directory
resource "azuread_directory_role" "user_admin" {
  display_name = "User Administrator"
}

resource "azuread_directory_role_assignment" "pa_user_admin" {
  role_id             = azuread_directory_role.user_admin.template_id
  principal_object_id = azuread_group.this["pa_user_admin"].object_id
}

# ------------------------------------------------------------ Ruoli custom
# "[PSN] PA User - Spoke": scrittura su tutto tranne la rete. Una role
# definition sottrae le notActions alle actions e non può riaggiungere azioni,
# quindi la parte di rete consentita (VNet, subnet, NSG) è un secondo ruolo.
resource "azurerm_role_definition" "pa_spoke" {
  name        = "[PSN] PA User - Spoke"
  scope       = var.root_management_group_id
  description = "Lettura su tutto, scrittura su tutte le risorse dello spoke eccetto la rete."

  permissions {
    actions = ["*"]
    not_actions = [
      "Microsoft.Network/*",
      "Microsoft.Authorization/*/write",
      "Microsoft.Authorization/*/delete",
      "Microsoft.Authorization/elevateAccess/Action",
      "Microsoft.Blueprint/blueprintAssignments/write",
      "Microsoft.Blueprint/blueprintAssignments/delete",
    ]
  }

  assignable_scopes = [var.root_management_group_id]
}

resource "azurerm_role_definition" "pa_spoke_network" {
  name        = "[PSN] PA User - Spoke Network"
  scope       = var.root_management_group_id
  description = "Lettura della rete; scrittura solo su Virtual Network, Subnet, NSG, NIC, zone DNS private e private endpoint."

  permissions {
    actions = [
      "Microsoft.Network/*/read",
      "Microsoft.Network/virtualNetworks/write",
      "Microsoft.Network/virtualNetworks/delete",
      "Microsoft.Network/virtualNetworks/subnets/*",
      "Microsoft.Network/networkSecurityGroups/*",
      "Microsoft.Network/networkInterfaces/*",
      "Microsoft.Network/privateDnsZones/*",
      "Microsoft.Network/privateEndpoints/*",
      "Microsoft.Network/routeTables/join/action",
    ]
    not_actions = [
      "Microsoft.Network/virtualNetworks/virtualNetworkPeerings/write",
      "Microsoft.Network/virtualNetworks/virtualNetworkPeerings/delete",
    ]
  }

  assignable_scopes = [var.root_management_group_id]
}

resource "azurerm_role_definition" "pa_hsm" {
  name        = "[PSN] PA User - Managed HSM"
  scope       = var.root_management_group_id
  description = "Sola lettura del Managed HSM."

  permissions {
    actions = [
      "Microsoft.KeyVault/managedHSMs/read",
      "Microsoft.Resources/subscriptions/resourceGroups/read",
    ]
  }

  assignable_scopes = [var.root_management_group_id]
}

resource "azurerm_role_definition" "pa_fw_policy" {
  name        = "[PSN] PA User - Child FW Policy"
  scope       = var.root_management_group_id
  description = "Lettura della Firewall Policy, scrittura solo su rule collection group e regole."

  permissions {
    actions = [
      "Microsoft.Network/firewallPolicies/read",
      "Microsoft.Network/firewallPolicies/ruleCollectionGroups/*",
      "Microsoft.Network/ipGroups/read",
    ]
  }

  assignable_scopes = [var.root_management_group_id]
}

# ------------------------------------------------------------ Assegnazioni
locals {
  assignments = {
    pa_spoke         = { scope = local.sub.workload, role_id = azurerm_role_definition.pa_spoke.role_definition_resource_id, role_name = null, group = "pa_spoke" }
    pa_spoke_network = { scope = local.sub.workload, role_id = azurerm_role_definition.pa_spoke_network.role_definition_resource_id, role_name = null, group = "pa_spoke" }
    pa_hsm           = { scope = var.managed_hsm_resource_group_id, role_id = azurerm_role_definition.pa_hsm.role_definition_resource_id, role_name = null, group = "pa_hsm_reader" }
    # Scope ristretto alla sola policy figlia (il manuale indica la subscription Connectivity).
    pa_fw_policy  = { scope = var.pa_firewall_policy_id, role_id = azurerm_role_definition.pa_fw_policy.role_definition_resource_id, role_name = null, group = "pa_fw_policy" }
    pa_hub_reader = { scope = local.sub.connectivity, role_id = null, role_name = "Reader", group = "pa_hub_reader" }
    psn_ops_conn  = { scope = local.sub.connectivity, role_id = null, role_name = "Contributor", group = "psn_ops" }
    psn_ops_mgmt  = { scope = local.sub.management, role_id = null, role_name = "Contributor", group = "psn_ops" }
    psn_soc_admin = { scope = local.sub.management, role_id = null, role_name = "Security Admin", group = "psn_soc_admin" }
    psn_soc       = { scope = var.sentinel_resource_group_id, role_id = null, role_name = "Microsoft Sentinel Contributor", group = "psn_soc" }
  }
}

resource "azurerm_role_assignment" "this" {
  for_each = local.assignments

  scope                = each.value.scope
  role_definition_id   = each.value.role_id
  role_definition_name = each.value.role_name
  principal_id         = azuread_group.this[each.value.group].object_id
  principal_type       = "Group"
}
