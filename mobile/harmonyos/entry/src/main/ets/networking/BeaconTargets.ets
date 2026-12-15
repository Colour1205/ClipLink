// Where a hidden device sends its beacon (see BeaconGates.hiddenTargets):
// every address a trusted, unblocked device is known by - the one stored with
// its trust, and the one its last beacon came from, which is newer after a
// DHCP change. Each address once.

import { TrustedDevice } from '../identity/TrustStore';
import { PeerBeacon } from './Discovery';
import { sameIdentityKey } from './PeerConnection';

export function trustedBeaconTargets(trusted: TrustedDevice[], heard: PeerBeacon[],
  isBlocked: (deviceId: string) => boolean): string[] {
  const targets: Set<string> = new Set<string>();
  for (const device of trusted) {
    if (isBlocked(device.publicKey)) continue;
    if (device.address !== undefined && device.address.length > 0) targets.add(device.address);
    const beacon: PeerBeacon | undefined = heard.find((b: PeerBeacon) => sameIdentityKey(b.deviceId, device.publicKey));
    if (beacon !== undefined && beacon.senderIp.length > 0) targets.add(beacon.senderIp);
  }
  return Array.from(targets);
}
