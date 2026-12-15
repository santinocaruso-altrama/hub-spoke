variable "prefix" {
  type = string
}

variable "location" {
  type = string
}

variable "tags" {
  type = map(string)
}

variable "hub_address_space" {
  type = string
}

variable "hub_subnets" {
  description = "Mappa nome subnet -> CIDR. Deve contenere AzureFirewallSubnet, AzureBastionSubnet, GatewaySubnet, snet-appgw, snet-dns-inbound, snet-dns-outbound."
  type        = map(string)
}

variable "spoke_prefixes" {
  type = list(string)
}

variable "onprem_address_prefixes" {
  type = list(string)
}

variable "dns_forwarding_rules" {
  type = map(object({
    domain_name = string
    target_ips  = list(string)
  }))
}

variable "log_analytics_workspace_id" {
  type = string
}

variable "web_backend_ips" {
  type = list(string)
}

variable "workload_subnets" {
  type = map(string)
}

variable "appgw_ssl_certificate" {
  type = object({
    pfx_path = string
    password = string
  })
  default   = null
  sensitive = true
}

variable "site_hostname" {
  type = string
}

variable "bastion_sku" {
  type = string
}

variable "bastion_tunneling_enabled" {
  type = bool
}

variable "controller_git_fqdns" {
  description = "FQDN git raggiungibili dalla subnet del controller Ansible."
  type        = list(string)
  default     = []
}
