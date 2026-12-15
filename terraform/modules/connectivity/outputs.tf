output "hub" {
  description = "Riferimenti alla VNet HUB usati dagli spoke per peering e link DNS."
  value = {
    vnet_id             = azurerm_virtual_network.hub.id
    vnet_name           = azurerm_virtual_network.hub.name
    resource_group_name = azurerm_resource_group.hub.name
    address_space       = var.hub_address_space
  }
}

output "firewall_private_ip" {
  value = azurerm_firewall.hub.ip_configuration[0].private_ip_address
}

output "firewall_public_ip" {
  value = azurerm_public_ip.firewall.ip_address
}

output "pa_firewall_policy_id" {
  value = azurerm_firewall_policy.pa.id
}

output "appgw_public_ip" {
  value = azurerm_public_ip.appgw.ip_address
}

output "bastion" {
  value = {
    name                = azurerm_bastion_host.hub.name
    resource_group_name = azurerm_resource_group.hub.name
    sku                 = azurerm_bastion_host.hub.sku
    tunneling_enabled   = var.bastion_tunneling_enabled
  }
}

output "dns_resolver_inbound_ip" {
  value = azurerm_private_dns_resolver_inbound_endpoint.hub.ip_configurations[0].private_ip_address
}

output "blob_private_dns_zone_id" {
  value = azurerm_private_dns_zone.blob.id
}
