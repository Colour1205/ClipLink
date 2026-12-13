// Which IP links a lost network takes down (docs/ble-v2-plan.md §3.4, trigger
// 1). A link whose local address was on that network goes. When that can't
// be told (the network's addresses or the link's own are unknown), only links
// to a peer on the local network go: an off-LAN link (a VPN, say) is left to
// its heartbeat.

const IPV4_MAPPED: string = '::ffff:';

function ipv4Parts(address: string): number[] | null {
  const parts: string[] = address.split('.');
  if (parts.length !== 4) return null;
  const out: number[] = [];
  for (const part of parts) {
    if (!/^\d{1,3}$/.test(part)) return null;
    const value: number = Number(part);
    if (value > 255) return null;
    out.push(value);
  }
  return out;
}

// A private, link-local or loopback address: the peer is on this side's LAN.
export function isLanAddress(address: string): boolean {
  const plain: string = address.toLowerCase().startsWith(IPV4_MAPPED) ? address.substring(IPV4_MAPPED.length) : address;
  const v4: number[] | null = ipv4Parts(plain);
  if (v4 !== null) {
    const a: number = v4[0];
    const b: number = v4[1];
    return a === 10 || a === 127 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168) ||
      (a === 169 && b === 254);
  }
  const v6: string = plain.toLowerCase();
  return v6 === '::1' || /^fe[89ab]/.test(v6) || /^f[cd]/.test(v6);
}

// lost: this device's addresses on the network that went, or null if unknown.
// remote unknown counts as LAN, where nearly every link is.
export function ranOverLostNetwork(local: string | null, remote: string | null, lost: string[] | null): boolean {
  if (lost !== null && local !== null) return lost.includes(local);
  return remote === null || isLanAddress(remote);
}
