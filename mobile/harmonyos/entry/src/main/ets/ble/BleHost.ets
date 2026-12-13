// What BleController needs from the app, so it knows nothing of the page.

import { BleLinkAdapter } from './BleLinkAdapter';

export interface BleHost {
  ownDeviceId: () => string;
  // Trusted devices that are not blocked.
  trustedPeers: () => Promise<string[]>;
  // The peer has a link in the connection map, IP or BLE.
  hasLink: (deviceId: string) => boolean;
  // The connectingTo reservation: false when a dial to it is already under way.
  reserve: (deviceId: string) => boolean;
  release: (deviceId: string) => void;
  // Runs the ClipLink handshake over an identified BLE link and registers it.
  // dialer: this side is the central. False when the handshake failed or the
  // peer turned out to be someone other than Ident said.
  openLink: (adapter: BleLinkAdapter, identDeviceId: string, dialer: boolean) => Promise<boolean>;
  log: (message: string) => void;
}
