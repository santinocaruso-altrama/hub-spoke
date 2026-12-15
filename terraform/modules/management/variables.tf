variable "prefix" {
  type = string
}

variable "location" {
  type = string
}

variable "tags" {
  type = map(string)
}

variable "tenant_id" {
  type = string
}

variable "log_retention_days" {
  type = number
}

variable "create_managed_hsm" {
  type = bool
}

variable "managed_hsm_admin_ids" {
  type = list(string)
}

variable "managed_hsm_soft_delete" {
  type = number

  validation {
    condition     = var.managed_hsm_soft_delete >= 7 && var.managed_hsm_soft_delete <= 90
    error_message = "La retention deve essere tra 7 e 90 giorni."
  }
}

variable "backup_private_endpoint" {
  description = "Subnet dello spoke Management per il private endpoint della cloud library."
  type        = string
}

variable "blob_private_dns_zone_id" {
  type = string
}
