output "root_management_group_id" {
  value = azurerm_management_group.root.id
}

output "management_group_ids" {
  value = {
    root         = azurerm_management_group.root.id
    management   = azurerm_management_group.management.id
    connectivity = azurerm_management_group.connectivity.id
    landingzone  = azurerm_management_group.landingzone.id
  }
}

output "not_allowed_resource_types_assignment_id" {
  value = azurerm_management_group_policy_assignment.not_allowed_types.id
}
