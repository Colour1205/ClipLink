// What BleController needs from the app, so it knows nothing of the page.

import { BleLinkAdapter } from './BleLinkAdapter';

export interface BleHost {
  ownDeviceId: () => string;
  // Trusted devices that are not blocked.
  trustedPeers: () => Promise<string[]>;
  // The peer has a link in the connection map, IP or BLE.
  hasLink: (deviceId: string) => boolean;
  // A BLE link to the peer is up, in the map or standing by.
  hasBleLink: (deviceId: string) => boolean;
  // Its IP link is up and it can't keep a BLE link beside it (an older build).
  refusesStandby: (deviceId: string) => boolean;
  // The BLE dial reservation, apart from IP dials: false when a BLE dial to it
  // is already under way.
  reserveBle: (deviceId: string) => boolean;
  releaseBle: (deviceId: string) => void;
  // Runs the ClipLink handshake over an identified BLE link and registers it.
  // dialer: this side is the central. False when the handshake failed or the
  // peer turned out to be someone other than Ident said.
  openLink: (adapter: BleLinkAdapter, identDeviceId: string, dialer: boolean) => Promise<boolean>;
  // Closes every BLE link, in the map and standing by.
  closeBleLinks: () => void;
  log: (message: string) => void;
}
