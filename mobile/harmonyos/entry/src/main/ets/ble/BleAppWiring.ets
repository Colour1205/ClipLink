// Builds the BLE fallback from the page's pieces, so Index only starts and
// stops it.

import { BleController } from './BleController';
import { BleHost } from './BleHost';
import { BleLinkAdapter } from './BleLinkAdapter';
import { BleAddressBook } from './BleAddressBook';
import { preferencesBookStore } from './BleAddressBookStore';
import { BleDialReservations } from './BleDialReservations';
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
  log: (message: string) => void;
}

export function makeBleController(deps: BleAppDeps): BleController {
  let controller: BleController | null = null;
  deps.opener.closed = (deviceId: string) => { controller?.bleLinkClosed(deviceId); };
  const opener: BleLinkOpener = new BleLinkOpener(deps.opener, deps.log);
  const bleDialing: BleDialReservations = new BleDialReservations();
  const host: BleHost = {
    ownDeviceId: deps.ownDeviceId,
    trustedPeers: async (): Promise<string[]> => {
      const devices: TrustedDevice[] = await deps.opener.trustStore.getAllTrustedDevices(deps.opener.context);
      return devices.map((d: TrustedDevice) => d.publicKey).filter((id: string) => !deps.isBlockedNow(id));
    },
    hasLink: (deviceId: string): boolean => deps.syncManager()?.isConnected(deviceId) ?? false,
    hasBleLink: (deviceId: string): boolean => deps.syncManager()?.hasBleLink(deviceId) ?? false,
    refusesStandby: (deviceId: string): boolean => deps.syncManager()?.refusesStandby(deviceId) ?? false,
    reserveBle: (deviceId: string): boolean => bleDialing.reserve(deviceId),
    releaseBle: (deviceId: string): void => { bleDialing.release(deviceId); },
    openLink: (adapter: BleLinkAdapter, identDeviceId: string): Promise<boolean> => opener.open(adapter, identDeviceId),
    closeBleLinks: (): void => { deps.syncManager()?.closeBleLinks(); },
    log: deps.log,
  };
  const book: BleAddressBook = new BleAddressBook(preferencesBookStore(deps.opener.context));
  controller = new BleController(host, (): BleKeyRing => deps.keys.ring, secureRandom, book);
  return controller;
}
