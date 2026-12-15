# Controller Ansible: alternativa al tunneling di Azure Bastion.
#
# Se il PSN non concede il tunneling (client nativo), Ansible non può partire dal
# PC dell'operatore. Si usa allora questa piccola VM nella subnet snet-mgmt:
#   operatore -> Bastion (portale, §3.2.5) -> controller -> SSH -> VM web
#
# Il controller nasce con Ansible installato, l'inventario delle VM web e una chiave
# SSH dedicata, autorizzata sulle VM web con l'estensione VMAccessForLinux.
# Come le altre VM della Landing Zone: disco cifrato BYOK, tag DataClassification.

locals {
  controller_on  = local.wl_enabled && try(local.wl.controller.enabled, false)
  controller_key = contains(keys(var.subnets), "snet-mgmt") ? "snet-mgmt" : null

  controller_inventory = yamlencode({
    all = {
      vars = {
        site_hostname         = local.wl.site_hostname
        firewall_private_ip   = var.firewall_private_ip
        appgw_subnet_prefix   = local.wl.appgw_subnet_prefix
        bastion_subnet_prefix = local.wl.bastion_prefix
        mgmt_subnet_prefix    = try(var.subnets["snet-mgmt"], "")
      }
      children = {
        web = {
          hosts = {
            for i, ip in local.wl.vm_ips : "vm-${var.name}-${format("%02d", i + 1)}" => {
              ansible_host = ip
              ansible_user = local.wl.admin_username
            }
          }
        }
      }
    }
  })
}

# Chiave del controller. La chiave privata finisce nello stato Terraform e nei
# custom_data della VM: usare un backend remoto cifrato con accesso ristretto.
resource "tls_private_key" "controller" {
  count     = local.controller_on ? 1 : 0
  algorithm = "ED25519"
}

resource "azurerm_network_interface" "controller" {
  count = local.controller_on ? 1 : 0

  name                = "nic-${var.name}-ansible"
  location            = var.location
  resource_group_name = azurerm_resource_group.workload[0].name
  tags                = var.tags

  ip_configuration {
    name                          = "ipconfig"
    subnet_id                     = one([for s in azurerm_virtual_network.spoke.subnet : s.id if s.name == local.controller_key])
    private_ip_address_allocation = "Static"
    private_ip_address            = local.wl.controller.ip
  }

  lifecycle {
    precondition {
      condition     = local.controller_key != null
      error_message = "Il controller Ansible richiede una subnet snet-mgmt nello spoke."
    }
  }
}

resource "azurerm_linux_virtual_machine" "controller" {
  count = local.controller_on ? 1 : 0

  name                            = "vm-${var.name}-ansible"
  location                        = var.location
  resource_group_name             = azurerm_resource_group.workload[0].name
  size                            = local.wl.controller.size
  admin_username                  = local.wl.admin_username
  disable_password_authentication = true
  network_interface_ids           = [azurerm_network_interface.controller[0].id]
  zone                            = "1"
  secure_boot_enabled             = true
  vtpm_enabled                    = true

  admin_ssh_key {
    username   = local.wl.admin_username
    public_key = local.wl.ssh_public_key
  }

  os_disk {
    name                   = "osdisk-${var.name}-ansible"
    caching                = "ReadWrite"
    storage_account_type   = "StandardSSD_LRS"
    disk_size_gb           = 32 # E4
    disk_encryption_set_id = azurerm_disk_encryption_set.this[0].id
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  # Nota: modificare custom_data (es. cambiando il numero di VM web) ricrea il controller.
  custom_data = base64encode(templatefile("${path.module}/templates/controller-cloud-init.yaml.tftpl", {
    admin_username = local.wl.admin_username
    private_key    = tls_private_key.controller[0].private_key_openssh
    inventory      = local.controller_inventory
  }))

  boot_diagnostics {}

  tags = merge(var.tags, {
    DataClassification = local.wl.data_classification
    role               = "ansible-controller"
  })
}

# Autorizza la chiave del controller sulle VM web senza ricrearle
# (cambiare admin_ssh_key su una VM esistente forzerebbe la sostituzione).
resource "azurerm_virtual_machine_extension" "controller_key" {
  count = local.controller_on ? local.vm_count : 0

  name                       = "VMAccessForLinux"
  virtual_machine_id         = azurerm_linux_virtual_machine.web[count.index].id
  publisher                  = "Microsoft.OSTCExtensions"
  type                       = "VMAccessForLinux"
  type_handler_version       = "1.5"
  auto_upgrade_minor_version = true
  tags                       = var.tags

  protected_settings = jsonencode({
    username = local.wl.admin_username
    ssh_key  = tls_private_key.controller[0].public_key_openssh
  })
}

# ------------------------------------------------------------------- NSG
resource "azurerm_network_security_rule" "controller_ssh_from_bastion" {
  count = local.controller_on ? 1 : 0

  name                        = "allow-bastion-ssh"
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = local.wl.bastion_prefix
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "22"
  resource_group_name         = azurerm_resource_group.network.name
  network_security_group_name = azurerm_network_security_group.this[local.controller_key].name
}

resource "azurerm_network_security_rule" "controller_deny_vnet_inbound" {
  count = local.controller_on ? 1 : 0

  name                        = "deny-other-vnet-inbound"
  priority                    = 4000
  direction                   = "Inbound"
  access                      = "Deny"
  protocol                    = "*"
  source_address_prefix       = "VirtualNetwork"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "*"
  resource_group_name         = azurerm_resource_group.network.name
  network_security_group_name = azurerm_network_security_group.this[local.controller_key].name
}

# SSH verso le VM web anche dal controller (traffico interno alla VNet).
resource "azurerm_network_security_rule" "web_ssh_from_controller" {
  count = local.controller_on && local.nsg_web_key != null ? 1 : 0

  name                        = "allow-controller-ssh"
  priority                    = 120
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = "${local.wl.controller.ip}/32"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "22"
  resource_group_name         = azurerm_resource_group.network.name
  network_security_group_name = azurerm_network_security_group.this[local.nsg_web_key].name
}
