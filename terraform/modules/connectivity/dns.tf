# DNS Private Resolver (manuale §3.2.3).
# Le VM usano l'IP del firewall come DNS; il DNS proxy inoltra all'endpoint
# inbound del resolver; l'endpoint outbound inoltra i domini on-premises.

resource "azurerm_private_dns_resolver" "hub" {
  name                = "dnspr-${var.prefix}-hub"
  location            = var.location
  resource_group_name = azurerm_resource_group.hub.name
  virtual_network_id  = azurerm_virtual_network.hub.id
  tags                = var.tags
}

resource "azurerm_private_dns_resolver_inbound_endpoint" "hub" {
  name                    = "in-${var.prefix}-hub"
  private_dns_resolver_id = azurerm_private_dns_resolver.hub.id
  location                = var.location
  tags                    = var.tags

  ip_configurations {
    private_ip_allocation_method = "Dynamic"
    subnet_id                    = azurerm_subnet.dns["snet-dns-inbound"].id
  }
}

resource "azurerm_private_dns_resolver_outbound_endpoint" "hub" {
  name                    = "out-${var.prefix}-hub"
  private_dns_resolver_id = azurerm_private_dns_resolver.hub.id
  location                = var.location
  subnet_id               = azurerm_subnet.dns["snet-dns-outbound"].id
  tags                    = var.tags
}

resource "azurerm_private_dns_resolver_dns_forwarding_ruleset" "hub" {
  name                                       = "dnsfrs-${var.prefix}-hub"
  resource_group_name                        = azurerm_resource_group.hub.name
  location                                   = var.location
  private_dns_resolver_outbound_endpoint_ids = [azurerm_private_dns_resolver_outbound_endpoint.hub.id]
  tags                                       = var.tags
}

resource "azurerm_private_dns_resolver_virtual_network_link" "hub" {
  name                      = "link-hub"
  dns_forwarding_ruleset_id = azurerm_private_dns_resolver_dns_forwarding_ruleset.hub.id
  virtual_network_id        = azurerm_virtual_network.hub.id
}

resource "azurerm_private_dns_resolver_forwarding_rule" "this" {
  for_each = var.dns_forwarding_rules

  name                      = each.key
  dns_forwarding_ruleset_id = azurerm_private_dns_resolver_dns_forwarding_ruleset.hub.id
  domain_name               = each.value.domain_name
  enabled                   = true

  dynamic "target_dns_servers" {
    for_each = each.value.target_ips
    content {
      ip_address = target_dns_servers.value
      port       = 53
    }
  }
}
