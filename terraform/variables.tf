variable "subscription_id" {
  type = string
}

variable "location" {
  type    = string
  default = "eastus"
}

variable "resource_group" {
  type    = string
  default = "rg-hub-network"
}

variable "vnet_prefix" {
  type    = string
  default = "10.100.0.0/16"
}

variable "workload_prefix" {
  type    = string
  default = "10.100.1.0/24"
}

variable "gateway_prefix" {
  type    = string
  default = "10.100.255.0/27"
}

variable "gateway_sku" {
  type    = string
  default = "VpnGw1AZ"
  validation {
    condition     = can(regex("^VpnGw[1-5]AZ$", var.gateway_sku))
    error_message = "Use an AZ SKU (VpnGw1AZ-VpnGw5AZ). Non-AZ SKUs can no longer be created."
  }
}

variable "onprem_public_ip" {
  type = string
}

variable "onprem_prefixes" {
  type    = list(string)
  default = ["10.10.0.0/16"]
}

variable "shared_key" {
  type        = string
  sensitive   = true
  description = "Pass via TF_VAR_shared_key or a Key Vault data source; never commit it."
}
