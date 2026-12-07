<#
.SYNOPSIS
  Deploy an Azure site-to-site VPN: VNet, GatewaySubnet, Standard public IP, VPN gateway (AZ SKU),
  local network gateway and an IPsec connection with a custom IPsec/IKE policy.

.NOTES
  Requires Az.Network, Az.Resources and Az.KeyVault (Install-Module Az). Run Connect-AzAccount first.
  The gateway takes 30-45 minutes to provision.
  The PSK is read from Key Vault (preferred) or a secure prompt. It is never hard-coded.

.EXAMPLE
  .\Deploy-S2SVpn.ps1 -ResourceGroup rg-hub-network -Location eastus -OnPremPublicIp 203.0.113.10 -OnPremPrefixes 10.10.0.0/16 -KeyVaultName kv-net -PskSecretName s2s-psk
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]   $ResourceGroup,
    [Parameter(Mandatory)] [string]   $Location,
    [Parameter(Mandatory)] [string]   $OnPremPublicIp,
    [string[]] $OnPremPrefixes = @('10.10.0.0/16'),
    [string]   $VNetName          = 'vnet-hub',
    [string]   $VNetPrefix        = '10.100.0.0/16',
    [string]   $WorkloadPrefix    = '10.100.1.0/24',
    [string]   $GatewaySubnet     = '10.100.255.0/27',
    [ValidateSet('VpnGw1AZ','VpnGw2AZ','VpnGw3AZ','VpnGw4AZ','VpnGw5AZ')]
    [string]   $GatewaySku        = 'VpnGw1AZ',
    [switch]   $EnableBgp,
    [int]      $AzureAsn          = 65515,
    [int]      $OnPremAsn         = 65010,
    [string]   $OnPremBgpPeerIp   = '169.254.21.1',
    [string]   $AzureApipaBgpIp   = '169.254.21.2',
    [string]   $KeyVaultName,
    [string]   $PskSecretName     = 's2s-psk'
)

$ErrorActionPreference = 'Stop'

# --- PSK ---
if ($KeyVaultName) {
    $psk = Get-AzKeyVaultSecret -VaultName $KeyVaultName -Name $PskSecretName -AsPlainText
} else {
    $sec = Read-Host -AsSecureString 'Enter the pre-shared key'
    $psk = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
}

# --- Resource group and VNet ---
New-AzResourceGroup -Name $ResourceGroup -Location $Location -Force | Out-Null

$snWork = New-AzVirtualNetworkSubnetConfig -Name 'snet-workload' -AddressPrefix $WorkloadPrefix
$snGw   = New-AzVirtualNetworkSubnetConfig -Name 'GatewaySubnet' -AddressPrefix $GatewaySubnet   # exact name, no NSG
$vnetParams = @{
    Name              = $VNetName
    ResourceGroupName = $ResourceGroup
    Location          = $Location
    AddressPrefix     = $VNetPrefix
    Subnet            = @($snWork, $snGw)
}
$vnet = New-AzVirtualNetwork @vnetParams -Force

# --- Public IP: Standard, static, zone-redundant ---
$pipParams = @{
    Name              = 'pip-vpngw-1'
    ResourceGroupName = $ResourceGroup
    Location          = $Location
    Sku               = 'Standard'
    AllocationMethod  = 'Static'
    Zone              = @(1, 2, 3)
}
$pip = New-AzPublicIpAddress @pipParams -Force

$gwSubnet = Get-AzVirtualNetworkSubnetConfig -Name 'GatewaySubnet' -VirtualNetwork $vnet
$ipConf   = New-AzVirtualNetworkGatewayIpConfig -Name 'gwipconfig1' -SubnetId $gwSubnet.Id -PublicIpAddressId $pip.Id

# --- VPN gateway (30-45 min) ---
$gwParams = @{
    Name                 = 'vpngw-hub'
    ResourceGroupName    = $ResourceGroup
    Location             = $Location
    IpConfigurations     = $ipConf
    GatewayType          = 'Vpn'
    VpnType              = 'RouteBased'
    GatewaySku           = $GatewaySku
    VpnGatewayGeneration = 'Generation1'
}
if ($EnableBgp) {
    $gwParams.EnableBgp = $true
    $gwParams.Asn       = $AzureAsn
}
Write-Host "Creating VPN gateway $GatewaySku (30-45 minutes)..." -ForegroundColor Cyan
$gw = New-AzVirtualNetworkGateway @gwParams

if ($EnableBgp) {
    # APIPA custom BGP address so the on-prem device can peer over 169.254.x.x
    $gw.BgpSettings.BgpPeeringAddresses[0].CustomBgpIpAddresses = @($AzureApipaBgpIp)
    $gw = Set-AzVirtualNetworkGateway -VirtualNetworkGateway $gw
}

# --- Local network gateway ---
$lngParams = @{
    Name              = 'lng-onprem'
    ResourceGroupName = $ResourceGroup
    Location          = $Location
    GatewayIpAddress  = $OnPremPublicIp
}
if ($EnableBgp) {
    $lngParams.AddressPrefix     = @("$OnPremBgpPeerIp/32")
    $lngParams.Asn               = $OnPremAsn
    $lngParams.BgpPeeringAddress = $OnPremBgpPeerIp
} else {
    $lngParams.AddressPrefix = $OnPremPrefixes
}
$lng = New-AzLocalNetworkGateway @lngParams -Force

# --- Custom IPsec/IKE policy (must match on-prem exactly) ---
$policyParams = @{
    IkeEncryption       = 'AES256'
    IkeIntegrity        = 'SHA256'
    DhGroup             = 'DHGroup14'
    IpsecEncryption     = 'AES256'
    IpsecIntegrity      = 'SHA256'
    PfsGroup            = 'PFS2048'
    SALifeTimeSeconds   = 27000
    SADataSizeKilobytes = 102400000
}
$policy = New-AzIpsecPolicy @policyParams

# --- Connection ---
$connParams = @{
    Name                   = 'cn-onprem'
    ResourceGroupName      = $ResourceGroup
    Location               = $Location
    VirtualNetworkGateway1 = $gw
    LocalNetworkGateway2   = $lng
    ConnectionType         = 'IPsec'
    ConnectionProtocol     = 'IKEv2'
    SharedKey              = $psk
    IpsecPolicies          = $policy
}
if ($EnableBgp) { $connParams.EnableBgp = $true }
New-AzVirtualNetworkGatewayConnection @connParams -Force | Out-Null

$gw = Get-AzVirtualNetworkGateway -Name 'vpngw-hub' -ResourceGroupName $ResourceGroup
Write-Host ''
Write-Host 'Done. Give these to the on-prem firewall team:' -ForegroundColor Green
[pscustomobject]@{
    AzureGatewayPublicIp = (Get-AzPublicIpAddress -Name 'pip-vpngw-1' -ResourceGroupName $ResourceGroup).IpAddress
    AzureVNetPrefix      = $VNetPrefix
    AzureAsn             = if ($EnableBgp) { $gw.BgpSettings.Asn } else { 'n/a' }
    AzureBgpPeerIp       = if ($EnableBgp) { $AzureApipaBgpIp } else { 'n/a' }
    Crypto               = 'IKEv2 AES256/SHA256 DH14, ESP AES256/SHA256 PFS14, 27000s'
} | Format-List
