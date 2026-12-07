// What the Pair a device screen shows, worked out from the page's state with
// nothing from ArkUI: the nearby devices that can be paired, the fingerprint
// split into blocks, and when the screen goes to two columns.
import { PeerBeacon } from '../networking/Discovery';

// From this content width the QR card and the ways to pair sit side by side:
// each column then has the 364 vp the wide QR card needs (its 300 vp plate
// and 32 vp padding), beside a 24 vp gap and the screen's 16 vp margins.
export const PAIRING_WIDE_MIN_VP: number = 800;
// The screen's widest, in either layout.
export const PAIRING_MAX_WIDTH_VP: number = 1040;
export const PAIRING_NARROW_MAX_WIDTH_VP: number = 680;

export function pairingWide(contentWidthVp: number): boolean {
  return contentWidthVp >= PAIRING_WIDE_MIN_VP;
}

// A device on the LAN that is neither paired nor blocked.
export interface NearbyPeer {
  deviceId: string;
  // The name its beacon sent, or null. Unsigned, so only ever a label.
  name: string | null;
  fingerprint: string;
}

// "D820·5AD4" as ["D820", "5AD4"]. Every platform shows the fingerprint as
// 8 hex characters with a middle dot (identity/DeviceName.deviceFingerprint).
export function fingerprintBlocks(fingerprint: string): string[] {
  return fingerprint.split('·').map((part: string) => part.trim()).filter((part: string) => part.length > 0);
}

// The same fingerprint on one line, spaced as the blocks read.
export function fingerprintSpaced(fingerprint: string): string {
  return fingerprintBlocks(fingerprint).join(' · ');
}

// One row per device, in an order that does not follow the beacons' arrival
// (they are prepended as they come): named devices first, by name, then by
// fingerprint. So a row never jumps when another device's beacon lands.
export function nearbyPeers(beacons: PeerBeacon[], isPairedOrBlocked: (deviceId: string) => boolean, ownDeviceId: string,
  fingerprintOf: (deviceId: string) => string): NearbyPeer[] {
  const byId: Map<string, NearbyPeer> = new Map<string, NearbyPeer>();
  for (const beacon of beacons) {
    if (beacon.deviceId === ownDeviceId || byId.has(beacon.deviceId) || isPairedOrBlocked(beacon.deviceId)) continue;
    byId.set(beacon.deviceId, { deviceId: beacon.deviceId, name: beacon.name, fingerprint: fingerprintOf(beacon.deviceId) });
  }
  return Array.from(byId.values()).sort(compareNearby);
}

function compareNearby(a: NearbyPeer, b: NearbyPeer): number {
  if (a.name !== null && b.name === null) return -1;
  if (a.name === null && b.name !== null) return 1;
  if (a.name !== null && b.name !== null && a.name !== b.name) return a.name.localeCompare(b.name);
  if (a.fingerprint !== b.fingerprint) return a.fingerprint < b.fingerprint ? -1 : 1;
  return a.deviceId < b.deviceId ? -1 : (a.deviceId > b.deviceId ? 1 : 0);
}

// nearbyPeers kept until one of its sources is replaced. Beacons arrive every
// two seconds per device but the page only replaces its beacon list when one
// says something new, so the rows are the same array between those changes
// and the list never rebuilds for nothing.
export class NearbyPeersMemo<T, B> {
  private trustedId: (t: T) => string;
  private blockedId: (b: B) => string;
  private sameKey: (a: string, b: string) => boolean;
  private fingerprintOf: (deviceId: string) => string;
  private beacons: PeerBeacon[] | null = null;
  private trusted: T[] | null = null;
  private blocked: B[] | null = null;
  private ownDeviceId: string = '';
  private peers: NearbyPeer[] = [];

  constructor(trustedId: (t: T) => string, blockedId: (b: B) => string, sameKey: (a: string, b: string) => boolean,
    fingerprintOf: (deviceId: string) => string) {
    this.trustedId = trustedId;
    this.blockedId = blockedId;
    this.sameKey = sameKey;
    this.fingerprintOf = fingerprintOf;
  }

  get(beacons: PeerBeacon[], trusted: T[], blocked: B[], ownDeviceId: string): NearbyPeer[] {
    if (beacons === this.beacons && trusted === this.trusted && blocked === this.blocked && ownDeviceId === this.ownDeviceId) {
      return this.peers;
    }
    this.beacons = beacons;
    this.trusted = trusted;
    this.blocked = blocked;
    this.ownDeviceId = ownDeviceId;
    const known: string[] = trusted.map((t: T) => this.trustedId(t)).concat(blocked.map((b: B) => this.blockedId(b)));
    this.peers = nearbyPeers(beacons, (deviceId: string) => known.some((id: string) => this.sameKey(id, deviceId)),
      ownDeviceId, this.fingerprintOf);
    return this.peers;
  }
}
