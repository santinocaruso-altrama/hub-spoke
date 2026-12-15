variable "name" {
  description = "Nome dello spoke, usato nei nomi delle risorse."
  type        = string
}

variable "location" {
  type = string
}

variable "tags" {
  type = map(string)
}

variable "address_space" {
  type = string
}

variable "subnets" {
  description = "Mappa nome subnet -> CIDR."
  type        = map(string)
}

variable "hub" {
  type = object({
    vnet_id             = string
    vnet_name           = string
    resource_group_name = string
    address_space       = string
  })
}

variable "firewall_private_ip" {
  type = string
}

variable "not_allowed_assignment_id" {
  description = "Assegnazione della policy 'Not allowed resource types' da esentare sul RG di routing. Null se lo spoke non è nella Landing Zone."
  type        = string
  default     = null
}

variable "private_dns_zones" {
  type    = list(string)
  default = []
}

variable "log_analytics_workspace_id" {
  type = string
}

variable "workload" {
  description = "VM web cifrate con chiave BYOK. enabled = false crea solo la rete."
  type = object({
    enabled             = bool
    cmk_key_id          = string
    cmk_identity_id     = string
    vm_ips              = list(string)
    vm_size             = string
    admin_username      = string
    ssh_public_key      = string
    data_classification = string
    appgw_subnet_prefix = string
    bastion_prefix      = string
    site_hostname       = optional(string, "")
    controller = optional(object({
      enabled = bool
      size    = string
      ip      = string
    }), { enabled = false, size = "Standard_B1ms", ip = null })
  })
  default = {
    enabled             = false
    cmk_key_id          = null
    cmk_identity_id     = null
    vm_ips              = []
    vm_size             = null
    admin_username      = null
    ssh_public_key      = null
    data_classification = "Ordinary"
    appgw_subnet_prefix = null
    bastion_prefix      = null
  }
}
