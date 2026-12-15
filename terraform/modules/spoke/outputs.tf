output "vnet_id" {
  value = azurerm_virtual_network.spoke.id
}

output "subnet_ids" {
  value = { for s in azurerm_virtual_network.spoke.subnet : s.name => s.id }
}

output "route_table_id" {
  value = azurerm_route_table.spoke.id
}

output "web_vms" {
  description = "VM web: nome, ID risorsa e IP privato (input per Ansible)."
  value = [
    for i, vm in azurerm_linux_virtual_machine.web : {
      name       = vm.name
      id         = vm.id
      private_ip = azurerm_network_interface.web[i].private_ip_address
      admin_user = vm.admin_username
    }
  ]
}

output "disk_encryption_set_id" {
  value = try(azurerm_disk_encryption_set.this[0].id, null)
}

output "ansible_controller" {
  description = "Controller Ansible (null se non creato)."
  value = local.controller_on ? {
    name       = azurerm_linux_virtual_machine.controller[0].name
    id         = azurerm_linux_virtual_machine.controller[0].id
    private_ip = azurerm_network_interface.controller[0].private_ip_address
    admin_user = local.wl.admin_username
  } : null
}
