variable "prefix" {
  type = string
}

variable "root_management_group_id" {
  type = string
}

variable "subscription_ids" {
  type = object({
    management   = string
    connectivity = string
    workload     = string
  })
}

variable "managed_hsm_resource_group_id" {
  type = string
}

variable "pa_firewall_policy_id" {
  type = string
}

variable "sentinel_resource_group_id" {
  type = string
}
