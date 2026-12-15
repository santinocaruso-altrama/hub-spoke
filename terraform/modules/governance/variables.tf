variable "prefix" {
  type = string
}

variable "location" {
  type = string
}

variable "parent_id" {
  type    = string
  default = null
}

variable "subscription_ids" {
  type = object({
    management   = string
    connectivity = string
    workload     = string
  })
}
