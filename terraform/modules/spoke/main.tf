# Spoke del modello Hub & Spoke (manuale §3.2.1-3.2.3).
# Il PSN crea: piano di indirizzamento, peering con l'HUB, UDR.
# La PA gestisce: subnet, NSG, zone DNS private, workload.

terraform {
  required_providers {
    azurerm = {
      source                = "hashicorp/azurerm"
      configuration_aliases = [azurerm.hub]
    }
    tls = {
      source = "hashicorp/tls"
    }
  }
}

resource "azurerm_resource_group" "network" {
  name     = "rg-${var.name}-network"
  location = var.location
  tags     = var.tags
}

# RG di competenza PSN con la sola route table: è esente dalla policy
# "Not allowed resource types", che nella Landing Zone vieta le route table.
resource "azurerm_resource_group" "routing" {
  name     = "rg-${var.name}-routing-psn"
  location = var.location
  tags     = merge(var.tags, { managed-by-psn = "true" })
}

resource "azurerm_resource_group_policy_exemption" "routing" {
  count = var.not_allowed_assignment_id != null ? 1 : 0

  name                 = "psn-routing-route-table"
  display_name         = "Route table PSN dello spoke"
  description          = "La UDR dello spoke è creata e gestita dal PSN (manuale §3.2.1)."
  resource_group_id    = azurerm_resource_group.routing.id
  policy_assignment_id = var.not_allowed_assignment_id
  exemption_category   = "Waiver"
}

# UDR: tutto il traffico (Internet, HUB, altri spoke) forzato verso il firewall.
resource "azurerm_route_table" "spoke" {
  name                          = "rt-psn-${var.name}"
  location                      = var.location
  resource_group_name           = azurerm_resource_group.routing.name
  bgp_route_propagation_enabled = false
  tags                          = var.tags

  route {
    name                   = "default-to-firewall"
    address_prefix         = "0.0.0.0/0"
    next_hop_type          = "VirtualAppliance"
    next_hop_in_ip_address = var.firewall_private_ip
  }

  route {
    name                   = "hub-to-firewall"
    address_prefix         = var.hub.address_space
    next_hop_type          = "VirtualAppliance"
    next_hop_in_ip_address = var.firewall_private_ip
  }

  depends_on = [azurerm_resource_group_policy_exemption.routing]
}

resource "azurerm_network_security_group" "this" {
  for_each = var.subnets

  name                = "nsg-${var.name}-${each.key}"
  location            = var.location
  resource_group_name = azurerm_resource_group.network.name
  tags                = var.tags
}

resource "azurerm_monitor_diagnostic_setting" "nsg" {
  for_each = var.subnets

  name                       = "diag-to-law"
  target_resource_id         = azurerm_network_security_group.this[each.key].id
  log_analytics_workspace_id = var.log_analytics_workspace_id

  enabled_log {
    category_group = "allLogs"
  }
}

# Subnet inline: nascono già con route table e NSG, così la policy
# "Subnets must have PSN Route Table" (Deny) non le blocca alla creazione.
resource "azurerm_virtual_network" "spoke" {
  name                = "vnet-${var.name}"
  location            = var.location
  resource_group_name = azurerm_resource_group.network.name
  address_space       = [var.address_space]
  dns_servers         = [var.firewall_private_ip] # DNS proxy del firewall
  tags                = var.tags

  dynamic "subnet" {
    for_each = var.subnets
    content {
      name                              = subnet.key
      address_prefixes                  = [subnet.value]
      route_table_id                    = azurerm_route_table.spoke.id
      security_group                    = azurerm_network_security_group.this[subnet.key].id
      default_outbound_access_enabled   = false
      private_endpoint_network_policies = "Enabled"
    }
  }
}

# ------------------------------------------------------------------ Peering
resource "azurerm_virtual_network_peering" "spoke_to_hub" {
  name                         = "peer-${var.name}-to-hub"
  resource_group_name          = azurerm_resource_group.network.name
  virtual_network_name         = azurerm_virtual_network.spoke.name
  remote_virtual_network_id    = var.hub.vnet_id
  allow_virtual_network_access = true
  allow_forwarded_traffic      = true
  use_remote_gateways          = false
}

resource "azurerm_virtual_network_peering" "hub_to_spoke" {
  provider = azurerm.hub

  name                         = "peer-hub-to-${var.name}"
  resource_group_name          = var.hub.resource_group_name
  virtual_network_name         = var.hub.vnet_name
  remote_virtual_network_id    = azurerm_virtual_network.spoke.id
  allow_virtual_network_access = true
  allow_forwarded_traffic      = true
  allow_gateway_transit        = false
}

# ------------------------------------------------------- Zone DNS private PA
# La PA crea la zona nello spoke; il link alla VNet HUB (Connectivity) la rende
# risolvibile dal Private Resolver e quindi dal DNS proxy del firewall.
resource "azurerm_private_dns_zone" "pa" {
  for_each = toset(var.private_dns_zones)

  name                = each.value
  resource_group_name = azurerm_resource_group.network.name
  tags                = var.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "pa_to_hub" {
  for_each = azurerm_private_dns_zone.pa

  name                  = "link-hub"
  resource_group_name   = azurerm_resource_group.network.name
  private_dns_zone_name = each.value.name
  virtual_network_id    = var.hub.vnet_id
  registration_enabled  = false
  tags                  = var.tags
}
