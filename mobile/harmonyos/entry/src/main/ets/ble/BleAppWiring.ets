// Builds the BLE fallback from the page's pieces, so Index only starts and
// stops it.

import { BleController } from './BleController';
import { BleHost } from './BleHost';
import { BleLinkAdapter } from './BleLinkAdapter';
import { BleKeyStore, secureRandom } from '../identity/BleKeyStore';
import { BleKeyRing } from '../identity/BleKeyRing';
import { TrustedDevice } from '../identity/TrustStore';
import { BleLinkOpener, BleOpenerDeps } from '../networking/BleLinkOpener';
import { SyncManager } from '../networking/SyncManager';

export interface BleAppDeps {
  // Everything but `closed`, which is wired to the controller here.
  opener: BleOpenerDeps;
  keys: BleKeyStore;
  syncManager: () => SyncManager | null;
  ownDeviceId: () => string;
  isBlockedNow: (deviceId: string) => boolean;
  // Index's dial reservations, shared with every other dial.
  connectingTo: Set<string>;
  log: (message: string) => void;
}

export function makeBleController(deps: BleAppDeps): BleController {
  let controller: BleController | null = null;
  deps.opener.closed = (deviceId: string) => { controller?.bleLinkClosed(deviceId); };
  const opener: BleLinkOpener = new BleLinkOpener(deps.opener, deps.log);
  const host: BleHost = {
    ownDeviceId: deps.ownDeviceId,
    trustedPeers: async (): Promise<string[]> => {
      const devices: TrustedDevice[] = await deps.opener.trustStore.getAllTrustedDevices(deps.opener.context);
      return devices.map((d: TrustedDevice) => d.publicKey).filter((id: string) => !deps.isBlockedNow(id));
    },
    hasLink: (deviceId: string): boolean => deps.syncManager()?.isConnected(deviceId) ?? false,
    reserve: (deviceId: string): boolean => {
      if (deps.connectingTo.has(deviceId)) return false;
      deps.connectingTo.add(deviceId);
      return true;
    },
    release: (deviceId: string): void => { deps.connectingTo.delete(deviceId); },
    openLink: (adapter: BleLinkAdapter, identDeviceId: string): Promise<boolean> => opener.open(adapter, identDeviceId),
    log: deps.log,
  };
  controller = new BleController(host, (): BleKeyRing => deps.keys.ring, secureRandom);
  return controller;
}
