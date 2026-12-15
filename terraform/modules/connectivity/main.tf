# Subscription Connectivity (gestita dal PSN): HUB del modello Hub & Spoke (manuale §3.2).

resource "azurerm_resource_group" "hub" {
  name     = "rg-${var.prefix}-connectivity"
  location = var.location
  tags     = var.tags
}

resource "azurerm_virtual_network" "hub" {
  name                = "vnet-${var.prefix}-hub"
  location            = var.location
  resource_group_name = azurerm_resource_group.hub.name
  address_space       = [var.hub_address_space]
  tags                = var.tags
}

resource "azurerm_subnet" "this" {
  for_each = { for k, v in var.hub_subnets : k => v if !contains(["snet-dns-inbound", "snet-dns-outbound"], k) }

  name                 = each.key
  resource_group_name  = azurerm_resource_group.hub.name
  virtual_network_name = azurerm_virtual_network.hub.name
  address_prefixes     = [each.value]
}

# Subnet delegate al DNS Private Resolver
resource "azurerm_subnet" "dns" {
  for_each = { for k, v in var.hub_subnets : k => v if contains(["snet-dns-inbound", "snet-dns-outbound"], k) }

  name                 = each.key
  resource_group_name  = azurerm_resource_group.hub.name
  virtual_network_name = azurerm_virtual_network.hub.name
  address_prefixes     = [each.value]

  delegation {
    name = "Microsoft.Network.dnsResolvers"
    service_delegation {
      name    = "Microsoft.Network/dnsResolvers"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}

# ------------------------------------------------------------ UDR dell'HUB
# Il traffico App Gateway -> spoke passa dal firewall (ispezione IDPS).
# La route di default resta verso Internet: requisito di App Gateway v2.
resource "azurerm_route_table" "appgw" {
  name                          = "rt-psn-appgw"
  location                      = var.location
  resource_group_name           = azurerm_resource_group.hub.name
  bgp_route_propagation_enabled = false
  tags                          = var.tags

  dynamic "route" {
    for_each = var.spoke_prefixes
    content {
      name                   = "to-spoke-${replace(replace(route.value, ".", "-"), "/", "_")}"
      address_prefix         = route.value
      next_hop_type          = "VirtualAppliance"
      next_hop_in_ip_address = azurerm_firewall.hub.ip_configuration[0].private_ip_address
    }
  }
}

resource "azurerm_subnet_route_table_association" "appgw" {
  subnet_id      = azurerm_subnet.this["snet-appgw"].id
  route_table_id = azurerm_route_table.appgw.id
}

# Verso on-premises (VPN PSN) dal GatewaySubnet: gli spoke passano dal firewall.
resource "azurerm_route_table" "gateway" {
  count = length(var.onprem_address_prefixes) > 0 ? 1 : 0

  name                          = "rt-psn-gateway"
  location                      = var.location
  resource_group_name           = azurerm_resource_group.hub.name
  bgp_route_propagation_enabled = true
  tags                          = var.tags

  dynamic "route" {
    for_each = var.spoke_prefixes
    content {
      name                   = "to-spoke-${replace(replace(route.value, ".", "-"), "/", "_")}"
      address_prefix         = route.value
      next_hop_type          = "VirtualAppliance"
      next_hop_in_ip_address = azurerm_firewall.hub.ip_configuration[0].private_ip_address
    }
  }
}

resource "azurerm_subnet_route_table_association" "gateway" {
  count = length(var.onprem_address_prefixes) > 0 ? 1 : 0

  subnet_id      = azurerm_subnet.this["GatewaySubnet"].id
  route_table_id = azurerm_route_table.gateway[0].id
}

# ----------------------------------------------------------------- Bastion
# Accesso amministrativo alle VM degli spoke (manuale §3.2.5).
# Il tunneling (client nativo, usato da Ansible dal PC dell'operatore) richiede lo
# SKU Standard ed è disattivabile: senza, si usa il controller Ansible nello spoke.
resource "azurerm_public_ip" "bastion" {
  name                = "pip-${var.prefix}-bastion"
  location            = var.location
  resource_group_name = azurerm_resource_group.hub.name
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = ["1", "2", "3"]
  tags                = var.tags
}

resource "azurerm_bastion_host" "hub" {
  name                = "bas-${var.prefix}-hub"
  location            = var.location
  resource_group_name = azurerm_resource_group.hub.name
  sku                 = var.bastion_sku
  tunneling_enabled   = var.bastion_tunneling_enabled
  ip_connect_enabled  = var.bastion_sku == "Standard"
  copy_paste_enabled  = true
  tags                = var.tags

  ip_configuration {
    name                 = "ipconfig"
    subnet_id            = azurerm_subnet.this["AzureBastionSubnet"].id
    public_ip_address_id = azurerm_public_ip.bastion.id
  }
}

resource "azurerm_monitor_diagnostic_setting" "bastion" {
  name                       = "diag-to-law"
  target_resource_id         = azurerm_bastion_host.hub.id
  log_analytics_workspace_id = var.log_analytics_workspace_id

  enabled_log {
    category_group = "allLogs"
  }
}

# --------------------------------------------------------- Private DNS zone
# Zone privatelink gestite dal PSN e collegate alla VNet HUB: il DNS proxy del
# firewall inoltra al Private Resolver, che le risolve.
resource "azurerm_private_dns_zone" "blob" {
  name                = "privatelink.blob.core.windows.net"
  resource_group_name = azurerm_resource_group.hub.name
  tags                = var.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "blob_hub" {
  name                  = "link-hub"
  resource_group_name   = azurerm_resource_group.hub.name
  private_dns_zone_name = azurerm_private_dns_zone.blob.name
  virtual_network_id    = azurerm_virtual_network.hub.id
  registration_enabled  = false
  tags                  = var.tags
}
