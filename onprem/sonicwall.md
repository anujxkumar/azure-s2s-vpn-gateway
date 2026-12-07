# SonicWall (SonicOS 7.x) -> Azure VPN Gateway

SonicOS is mostly configured in the web UI, so this is a click-path rather than CLI.

## Tunnel interface VPN (route-based, recommended)
1. **Network → IPSec VPN → Rules and Settings → Add**
   - Policy type: **Tunnel Interface**
   - Authentication: **IKE using Preshared Secret**
   - Name: `AZURE-VPN`
   - IPsec Primary Gateway: `<AZURE_GW_IP>`
   - Shared secret: from your password vault
2. **Proposals**
   - IKE (Phase 1): Exchange **IKEv2**, DH Group **14**, Encryption **AES-256**, Authentication **SHA256**, Life time **28800**
   - IPsec (Phase 2): Protocol **ESP**, Encryption **AES-256**, Authentication **SHA256**, **Enable PFS** with DH Group **14**, Life time **27000**
3. **Advanced:** enable **Keep Alive**; leave *Suppress automatic Access Rules* unchecked unless you write rules manually.
4. **Network → System → Interfaces → Add VPN Tunnel Interface:** bind it to `AZURE-VPN` (numbered with 169.254.21.1/30 if you use BGP).
5. **Network → System → Dynamic Routing / Route Policies → Add**
   - Source: Any · Destination: address object `Azure-VNet` (10.100.0.0/16) · Service: Any
   - Interface: the VPN tunnel interface
6. **Policy → Rules and Policies → Access Rules:** allow LAN → VPN and VPN → LAN for the required services.

## Policy-based alternative
If you must use a **Site to Site** policy (local network = LAN subnets, remote network = Azure VNet), enable **Use policy-based traffic selectors** on the Azure connection and keep the IKEv2 and crypto settings identical.

## Verify
- **Monitor → VPN Status:** the tunnel shows both SAs.
- **Investigate → Logs:** filter on VPN IKE for negotiation errors.
