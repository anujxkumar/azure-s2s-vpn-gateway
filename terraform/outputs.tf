output "vpn_gateway_public_ip" {
  value       = azurerm_public_ip.vpngw.ip_address
  description = "Give this to the on-prem firewall team as the remote gateway."
}
