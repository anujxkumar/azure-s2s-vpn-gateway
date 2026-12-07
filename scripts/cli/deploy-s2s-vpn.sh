#!/usr/bin/env bash
# Deploy an Azure S2S VPN with Azure CLI (static routing; see README for BGP).
# Usage: RG=rg-hub-network LOC=eastus ONPREM_IP=203.0.113.10 ONPREM_PREFIX=10.10.0.0/16 KV=kv-net ./deploy-s2s-vpn.sh
#        (omit KV to be prompted for the pre-shared key)
set -eo pipefail

for v in RG LOC ONPREM_IP ONPREM_PREFIX; do
  if [ -z "$(printenv $v)" ]; then echo "Set $v first"; exit 1; fi
done
VNET=vnet-hub
SKU=VpnGw1AZ

if [ -n "$KV" ]; then
  PSK=$(az keyvault secret show --vault-name "$KV" --name s2s-psk --query value -o tsv)
else
  read -rsp "Pre-shared key: " PSK; echo
fi

az group create -n "$RG" -l "$LOC" -o none

az network vnet create -g "$RG" -n "$VNET" --address-prefixes 10.100.0.0/16 \
  --subnet-name snet-workload --subnet-prefixes 10.100.1.0/24 -o none
az network vnet subnet create -g "$RG" --vnet-name "$VNET" -n GatewaySubnet \
  --address-prefixes 10.100.255.0/27 -o none

az network public-ip create -g "$RG" -n pip-vpngw-1 --sku Standard \
  --allocation-method Static --zone 1 2 3 -o none

echo "Creating VPN gateway ($SKU), 30-45 minutes..."
az network vnet-gateway create -g "$RG" -n vpngw-hub --vnet "$VNET" \
  --public-ip-addresses pip-vpngw-1 --gateway-type Vpn --vpn-type RouteBased \
  --sku "$SKU" --vpn-gateway-generation Generation1 -o none

az network local-gateway create -g "$RG" -n lng-onprem \
  --gateway-ip-address "$ONPREM_IP" --local-address-prefixes "$ONPREM_PREFIX" -o none

az network vpn-connection create -g "$RG" -n cn-onprem \
  --vnet-gateway1 vpngw-hub --local-gateway2 lng-onprem --shared-key "$PSK" -o none

# Custom IPsec/IKE policy (mirror on the on-prem firewall)
az network vpn-connection ipsec-policy add -g "$RG" --connection-name cn-onprem \
  --ike-encryption AES256 --ike-integrity SHA256 --dh-group DHGroup14 \
  --ipsec-encryption AES256 --ipsec-integrity SHA256 --pfs-group PFS2048 \
  --sa-lifetime 27000 --sa-max-size 102400000 -o none

echo "Azure gateway public IP:"
az network public-ip show -g "$RG" -n pip-vpngw-1 --query ipAddress -o tsv
echo "Check status: az network vpn-connection show -g $RG -n cn-onprem --query connectionStatus -o tsv"
