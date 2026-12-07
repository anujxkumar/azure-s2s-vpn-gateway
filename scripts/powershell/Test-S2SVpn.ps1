<#
.SYNOPSIS
  Validate an Azure S2S VPN: connection status, traffic counters, BGP peers and learned routes,
  and effective routes on a test VM NIC.

.EXAMPLE
  .\Test-S2SVpn.ps1 -ResourceGroup rg-hub-network -GatewayName vpngw-hub -ConnectionName cn-onprem -TestNicName nic-vm-test01
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $ResourceGroup,
    [Parameter(Mandatory)] [string] $GatewayName,
    [Parameter(Mandatory)] [string] $ConnectionName,
    [string] $TestNicName
)

$cn = Get-AzVirtualNetworkGatewayConnection -Name $ConnectionName -ResourceGroupName $ResourceGroup
'== Connection =='
[pscustomobject]@{
    Status     = $cn.ConnectionStatus
    IngressMB  = [math]::Round($cn.IngressBytesTransferred / 1MB, 2)
    EgressMB   = [math]::Round($cn.EgressBytesTransferred / 1MB, 2)
    Protocol   = $cn.ConnectionProtocol
    BgpEnabled = $cn.EnableBgp
} | Format-List

if ($cn.ConnectionStatus -ne 'Connected') {
    Write-Warning 'Tunnel is not connected. Run Network Watcher VPN troubleshoot and check the IKE logs.'
}

$gw = Get-AzVirtualNetworkGateway -Name $GatewayName -ResourceGroupName $ResourceGroup
if ($gw.EnableBgp) {
    '== BGP peers =='
    Get-AzVirtualNetworkGatewayBgpPeerStatus -VirtualNetworkGatewayName $GatewayName -ResourceGroupName $ResourceGroup |
        Select-Object Neighbor, Asn, State, RoutesReceived, ConnectedDuration | Format-Table
    '== Learned routes =='
    Get-AzVirtualNetworkGatewayLearnedRoute -VirtualNetworkGatewayName $GatewayName -ResourceGroupName $ResourceGroup |
        Select-Object Network, NextHop, Origin, AsPath | Format-Table
}

if ($TestNicName) {
    "== Effective routes on $TestNicName =="
    Get-AzEffectiveRouteTable -NetworkInterfaceName $TestNicName -ResourceGroupName $ResourceGroup |
        Where-Object { $_.NextHopType -eq 'VirtualNetworkGateway' } |
        Select-Object @{n='Prefix';e={$_.AddressPrefix -join ','}}, NextHopType, State | Format-Table
}
