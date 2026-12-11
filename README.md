# Azure Site-to-Site VPN with VPN Gateway

> **Use this when:** you need an encrypted IPsec tunnel between an on-premises site (FortiGate, Palo Alto, SonicWall or similar) and an Azure virtual network, optionally with BGP and active-active gateways.
> **Platforms:** Azure VPN Gateway (AZ SKUs), FortiOS 7.x, PAN-OS 10.x+, SonicOS 7.x  ·  **Effort:** 4–8 h (gateway provisioning alone takes 30–45 min)  ·  **Risk:** Medium

> [!NOTE]
> **In plain words:** A site-to-site VPN is a permanent, encrypted tunnel between your office firewall and your Azure network, so the two behave like one network. This guide builds both ends of the tunnel, with ready settings for FortiGate, Palo Alto and SonicWall.
>
> **Who it helps:** Anyone connecting an office to Azure.  
> **What you end up with:** A stable tunnel, office and Azure servers able to talk to each other, and monitoring in place.  
> **Real-world size:** 4–8 hours. Creating the Azure gateway alone takes 30–45 minutes.

**At a glance**

```mermaid
flowchart LR
  OP["On-prem firewall<br/>FortiGate, Palo Alto,<br/>SonicWall"] <-- "IPsec IKEv2" --> GW["Azure VPN gateway"]
  LNG["Local network gateway<br/>on-prem ranges"] -.-> GW
  GW --> V["Azure VNet"]
  V --> SP["Peered spokes<br/>use remote gateway"]
```

Deployment options in this repo (pick one; all build the same thing):

| Method | Path |
|---|---|
| Azure PowerShell (Az module) | [`scripts/powershell/Deploy-S2SVpn.ps1`](scripts/powershell/Deploy-S2SVpn.ps1) |
| Azure CLI | [`scripts/cli/deploy-s2s-vpn.sh`](scripts/cli/deploy-s2s-vpn.sh) |
| Terraform (azurerm) | [`terraform/`](terraform/) |
| On-prem side configs | [`onprem/`](onprem/) (FortiGate, Palo Alto, SonicWall) |
| Validation | [`scripts/powershell/Test-S2SVpn.ps1`](scripts/powershell/Test-S2SVpn.ps1) |

---

## See it in action

[![Azure hub-and-spoke simulation with a site-to-site VPN to the office](https://anujxkumar.github.io/assets/shot-azure-brief.jpg)](https://anujxkumar.github.io/azure.html)

*Azure hub-and-spoke simulation with a site-to-site VPN to the office. The simulation uses a fictional company (Contoso) and runs in your browser. [Try it yourself](https://anujxkumar.github.io/azure.html) (free, no sign-up).*

## Contents
- [1. Overview & scope](#1-overview--scope)
- [2. Review / discovery](#2-review--discovery)
- [3. Planning](#3-planning)
- [4. Deployment / configuration](#4-deployment--configuration)
- [5. Validation & testing](#5-validation--testing)
- [6. Rollback](#6-rollback)
- [7. Common pitfalls (from Microsoft and vendor documentation)](#7-common-pitfalls-from-microsoft-and-vendor-documentation)
- [8. Lessons learned (to apply on every build)](#8-lessons-learned-to-apply-on-every-build)
- [References](#references)

## 1. Overview & scope

~~~mermaid
flowchart LR
  subgraph OnPrem["On-premises (10.10.0.0/16)"]
    FW["Edge firewall<br/>public IP 203.0.113.10"]
  end
  subgraph Azure["Azure hub VNet 10.100.0.0/16"]
    GW["VPN Gateway VpnGw1AZ<br/>GatewaySubnet 10.100.255.0/27"]
    WL["Workload subnet<br/>10.100.1.0/24"]
  end
  FW <-->|"IKEv2 / IPsec<br/>(optional BGP)"| GW
  GW --- WL
~~~

**In scope:** resource group, VNet, GatewaySubnet, Standard public IP(s), virtual network gateway, local network gateway, connection with a custom IPsec/IKE policy, optional BGP and active-active, on-prem firewall configuration, validation and monitoring.
**Out of scope:** ExpressRoute, Virtual WAN, point-to-site (see [azure-p2s-vpn-entra-id](https://github.com/anujxkumar/azure-p2s-vpn-entra-id)).

---

## 2. Review / discovery

### Collect before you start
| Item | Why | Example |
|---|---|---|
| On-prem public IP (must be **static**) | Local network gateway address | `203.0.113.10` |
| On-prem address spaces that must reach Azure | Local network gateway prefixes / BGP | `10.10.0.0/16` |
| Azure VNet address space | Must **not** overlap on-prem or other VNets | `10.100.0.0/16` |
| Firewall vendor, model, firmware | IKEv2 support, crypto support, route-based VTI support | FortiGate 7.4 |
| Throughput need | SKU choice | 300 Mbps |
| BGP needed? | Multiple prefixes, redundancy, transit | Yes / No |
| Is there NAT in front of the on-prem firewall? | NAT-T and identity settings | No |

### Questions to ask the client
1. Which on-prem subnets need Azure access, and which Azure subnets need on-prem access?
2. Is there a second ISP or second firewall? (This decides active-active and multiple tunnels.)
3. Does any on-prem range overlap with planned Azure ranges? If yes, you need NAT rules on the gateway.
4. Who can change the on-prem firewall, and when is the change window?

---

## 3. Planning

### SKU selection (current state)
New gateways must use **AZ SKUs**. Non-AZ SKUs (VpnGw1–5) can no longer be created and are being retired; existing ones are migrated to their AZ equivalents. The Basic SKU still exists but has no BGP, no active-active, no custom IPsec policy, and can only be created from PowerShell/CLI, so avoid it for anything beyond a lab.

| SKU | Typical use | BGP | Active-active |
|---|---|---|---|
| VpnGw1AZ | Small/medium site, < ~650 Mbps aggregate | Yes | Yes |
| VpnGw2AZ | Several sites or ~1 Gbps | Yes | Yes |
| VpnGw3AZ+ | High throughput / many tunnels | Yes | Yes |

Check the current SKU table in the Microsoft docs before ordering. Throughput figures change.

### Design decisions
| Decision | Recommendation | Reason |
|---|---|---|
| VPN type | **Route-based** | Required for IKEv2, BGP, active-active and multiple sites |
| GatewaySubnet size | **/27** (minimum), /26 if you may add ExpressRoute coexistence | Too small a subnet blocks future changes and SKU migration |
| Public IP | **Standard SKU, static, zone-redundant** | Basic public IPs are retired for gateways |
| Crypto | Custom IPsec/IKE policy: IKEv2, AES256, SHA256, DH group 14, PFS 14, SA lifetime 27000 s | Pin both ends to the same proposal instead of relying on defaults |
| Routing | Static prefixes for 1–2 subnets; **BGP** when there are many prefixes or two tunnels | BGP handles failover between tunnels automatically |
| Active-active | Use it when the on-prem side has two IPs or two firewalls | Survives gateway instance maintenance without dropping the tunnel |

### Address plan (example)
| Item | Value |
|---|---|
| Azure VNet | 10.100.0.0/16 |
| GatewaySubnet | 10.100.255.0/27 |
| Workload subnet | 10.100.1.0/24 |
| Azure BGP ASN | 65515 (default) |
| On-prem BGP ASN | 65010 |
| On-prem BGP peer IP | 169.254.21.1 (APIPA) or an on-prem loopback |
| Azure custom BGP APIPA | 169.254.21.2 |

### Risk register
| Risk | Mitigation |
|---|---|
| Gateway provisioning takes 30–45 min and blocks other changes | Deploy the gateway first, configure the rest while it builds |
| Crypto mismatch, tunnel never establishes | Custom IPsec policy on both ends, documented in the worksheet |
| Overlapping address space | Check before building; use gateway NAT rules if overlap can't be avoided |
| Asymmetric routing with a second path (ExpressRoute or another VPN) | Decide path preference; use BGP AS-path prepend or connection weights |
| PSK exposed in scripts | Read the PSK from Key Vault or a secure prompt, never hard-code it |

---

## 4. Deployment / configuration
### Run it (pick one method)
Each method builds Phases 1–4 below. Fill in your own names, prefixes and public IP first.

**Azure PowerShell** with [`Deploy-S2SVpn.ps1`](scripts/powershell/Deploy-S2SVpn.ps1) (see its `param()` block for the PSK, BGP and SKU options):
```powershell
Connect-AzAccount
Set-AzContext -Subscription '<subscription>'
.\scripts\powershell\Deploy-S2SVpn.ps1 -ResourceGroup rg-hub-network -Location eastus `
    -OnPremPublicIp 203.0.113.10 -OnPremPrefixes '10.10.0.0/16' `
    -VNetName vnet-hub -VNetPrefix '10.100.0.0/16' -GatewaySubnet '10.100.255.0/27'
```
**Azure CLI** with [`deploy-s2s-vpn.sh`](scripts/cli/deploy-s2s-vpn.sh): edit the variables at the top, then in Cloud Shell (bash):
```bash
bash scripts/cli/deploy-s2s-vpn.sh
```
**Terraform** in [`terraform/`](terraform/): copy [`terraform.tfvars.example`](terraform/terraform.tfvars.example) to `terraform.tfvars`, fill it in, then:
```bash
cd terraform
terraform init
terraform plan -out s2s.tfplan
terraform apply s2s.tfplan
```
**On-prem side:** [`onprem/fortigate.conf`](onprem/fortigate.conf), [`onprem/paloalto.set`](onprem/paloalto.set), [`onprem/sonicwall.md`](onprem/sonicwall.md).

**Validate** with [`Test-S2SVpn.ps1`](scripts/powershell/Test-S2SVpn.ps1):
```powershell
.\scripts\powershell\Test-S2SVpn.ps1 -ResourceGroup rg-hub-network -GatewayName vgw-hub -ConnectionName cn-onprem -TestNicName nic-test-vm
```

### Phase 1: Network foundation
1. Create the resource group and VNet with a workload subnet.
2. Add a subnet named exactly **GatewaySubnet** (/27 or larger). Do **not** attach an NSG to GatewaySubnet.
3. Create a **Standard, static** public IP (zone-redundant: zones 1, 2, 3). Create a second one for active-active.

### Phase 2: Virtual network gateway (30–45 min)
4. Create the gateway: type **Vpn**, VPN type **RouteBased**, SKU **VpnGw1AZ** (or higher), generation Generation1 or 2 as supported by the SKU.
5. If BGP is needed, enable it and set the ASN (default 65515). For APIPA peering, add a custom BGP IP in 169.254.21.0–169.254.22.255.
6. Record the gateway public IP(s) and BGP peer IP(s). The on-prem side needs them.

### Phase 3: Local network gateway
7. Create the local network gateway with the on-prem **public IP** and:
   - **Static routing:** the on-prem address prefixes, or
   - **BGP:** only the on-prem BGP peer IP as a /32, plus the on-prem ASN.

### Phase 4: Connection
8. Create a **Site-to-site (IPsec)** connection between the two gateways with a strong PSK (32+ random characters) from Key Vault.
9. Apply the custom IPsec/IKE policy (IKEv2, AES256/SHA256, DH14, PFS14, lifetime 27000 s). Enable **policy-based traffic selectors** only if the on-prem device is policy-based.
10. Enable BGP on the connection if you use it.

### Phase 5: On-prem firewall
11. Build the matching side from [`onprem/`](onprem/): IKE gateway pointing to the Azure gateway IP, identical crypto, tunnel interface, routes (or BGP neighbor), security policies in both directions with NAT disabled.

### Phase 6: Routing inside Azure
12. If traffic must pass through an Azure Firewall or NVA, add a UDR on GatewaySubnet that sends spoke prefixes to the firewall, and UDRs on spokes that send on-prem prefixes to the firewall. See [azure-firewall-hub-spoke](https://github.com/anujxkumar/azure-firewall-hub-spoke).
13. For hub-spoke, enable **Use remote gateway** on the spoke peering and **Allow gateway transit** on the hub peering.

---

## 5. Validation & testing

| # | Test | Expected | How |
|---|---|---|---|
| 1 | Connection status | `Connected` | `Get-AzVirtualNetworkGatewayConnection` → ConnectionStatus |
| 2 | Bytes in/out increasing | Both > 0 | Same output, IngressBytesTransferred / EgressBytesTransferred |
| 3 | BGP peers | `Connected`, routes learned | `Get-AzVirtualNetworkGatewayBgpPeerStatus`, `Get-AzVirtualNetworkGatewayLearnedRoute` |
| 4 | On-prem → Azure VM | Ping / RDP works | From an on-prem host to the VM private IP |
| 5 | Azure VM → on-prem | Works | `Test-NetConnection 10.10.1.10 -Port 445` |
| 6 | Effective routes on the VM NIC | On-prem prefixes via VirtualNetworkGateway | Portal → NIC → Effective routes |
| 7 | Failover (active-active) | Tunnel 2 keeps traffic flowing | Disable tunnel 1 on the firewall |

All of these are scripted in [`Test-S2SVpn.ps1`](scripts/powershell/Test-S2SVpn.ps1).

### Troubleshooting order
1. **Phase 1 down:** check the public IPs on both sides, the PSK, IKE version and proposals. Run **VPN troubleshoot** in Network Watcher (it writes IKE logs to a storage account).
2. **Phase 1 up, phase 2 down:** traffic selectors or PFS mismatch. Route-based on both sides should use 0.0.0.0/0 selectors.
3. **Tunnel up, no traffic:** missing route on-prem, missing security policy, NSG on the workload subnet, or a UDR sending traffic elsewhere.
4. **Intermittent drops:** SA lifetime mismatch, DPD settings, or the on-prem device initiating with a different identity.

---

## 6. Rollback
- Delete the **connection** first: traffic stops, nothing else changes.
- The gateway can stay in place (it is billed per hour) or be deleted; re-creating it takes 30–45 min and may assign a new public IP unless you keep the IP resource.
- On-prem: disable the tunnel interface and remove the policies added for Azure.

---

## 7. Common pitfalls (from Microsoft and vendor documentation)

These are well-known issues documented by Microsoft and firewall vendors, listed so you can check for them up front.

| # | Pitfall | Effect | Prevention |
|---|---|---|---|
| P1 | GatewaySubnet smaller than /27 | Blocks some configurations and SKU migrations | Use /27 or larger from day one |
| P2 | NSG or UDR with 0.0.0.0/0 on GatewaySubnet | Breaks gateway control-plane traffic | Never attach an NSG; only use specific prefixes in GatewaySubnet UDRs |
| P3 | Default crypto on both ends | Proposals don't match; phase 1 or 2 fails | Use a custom IPsec/IKE policy and mirror it exactly |
| P4 | Policy-based on-prem device against a route-based gateway | Phase 2 fails | Use route-based VTI on-prem, or enable policy-based traffic selectors on the connection |
| P5 | Local network gateway prefixes include the BGP peer subnet incorrectly | Routing loops or no routes | With BGP, put only the peer IP /32 in the LNG |
| P6 | Overlapping on-prem and Azure ranges | Traffic black-holed | Re-plan addressing or use VPN Gateway NAT rules |
| P7 | Spoke peering without "Use remote gateway" | Spokes can't reach on-prem | Enable gateway transit on the hub and remote gateway on the spoke |
| P8 | Creating a non-AZ SKU from old scripts | Deployment fails | Use VpnGw1AZ+ in every template |

---

## 8. Lessons learned (to apply on every build)
1. Start the gateway deployment first. It is the long pole.
2. Write the crypto worksheet before touching either side, and configure both ends from it.
3. Keep the PSK in Key Vault and read it at deploy time.
4. Turn on diagnostic logs (GatewayDiagnosticLog, TunnelDiagnosticLog, IKEDiagnosticLog, RouteDiagnosticLog) to Log Analytics on day one.

## Symptoms and error messages this guide helps with

If you searched for one of these, you're in the right place:

- **Azure site-to-site VPN connection status "Not connected"**: Shared key, IKE/IPsec parameters or local network gateway values don't match.
- **IKE phase 1 or phase 2 fails between Azure VPN Gateway and an on-prem firewall**: Custom IPsec/IKE policy and traffic selectors.
- **BGP peer not established on Azure VPN Gateway**: ASN, APIPA/BGP peer addresses and reachability.
- **Policy-based vs route-based VPN on Azure**: Which one to pick and how to connect to policy-based devices.
- **Azure VPN Gateway SKU choice and active-active design**: Sizing and high availability.

## References
**Microsoft Learn: VPN Gateway**
- [Tutorial: create a site-to-site VPN connection in the portal](https://learn.microsoft.com/azure/vpn-gateway/tutorial-site-to-site-portal)
- [Create a site-to-site connection with PowerShell](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-create-site-to-site-rm-powershell)
- [Create a site-to-site connection with Azure CLI](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-howto-site-to-site-resource-manager-cli)
- [About VPN Gateway SKUs](https://learn.microsoft.com/azure/vpn-gateway/about-gateway-skus)
- [VPN Gateway SKU consolidation and migration](https://learn.microsoft.com/azure/vpn-gateway/gateway-sku-consolidation)
- [Create a VPN gateway (including active-active)](https://learn.microsoft.com/azure/vpn-gateway/tutorial-create-gateway-portal)
- [Configure custom IPsec/IKE connection policies](https://learn.microsoft.com/azure/vpn-gateway/ipsec-ike-policy-howto)
- [About BGP with VPN Gateway](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-bgp-overview)
- [About VPN devices and IPsec/IKE parameters](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-about-vpn-devices)
- [VPN Gateway NAT](https://learn.microsoft.com/azure/vpn-gateway/nat-overview)
- [Highly available cross-premises connectivity](https://learn.microsoft.com/azure/vpn-gateway/vpn-gateway-highlyavailable)
- [Troubleshoot VPN Gateway with diagnostic logs](https://learn.microsoft.com/troubleshoot/azure/vpn-gateway/troubleshoot-vpn-with-azure-diagnostics)
- [Network Watcher VPN troubleshoot](https://learn.microsoft.com/azure/network-watcher/vpn-troubleshoot-overview)
- [Virtual network peering and gateway transit](https://learn.microsoft.com/azure/virtual-network/virtual-network-peering-overview)

**Terraform (azurerm)**
- [azurerm_virtual_network_gateway](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/virtual_network_gateway)
- [azurerm_local_network_gateway](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/local_network_gateway)
- [azurerm_virtual_network_gateway_connection](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/virtual_network_gateway_connection)
