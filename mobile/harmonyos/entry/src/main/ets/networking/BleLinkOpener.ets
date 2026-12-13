// The ClipLink handshake over an identified BLE link (docs/ble-fallback-design.md
// §3, After Ident): strangers are refused outright, the handshake's identity
// must be the device Ident found, and the link becomes a BLE PeerConnection
// with its throughput remembered per peer for the app run.

import { common } from '@kit.AbilityKit';
import { DeviceIdentity } from '../identity/DeviceIdentity';
import { PassphraseKeyStore } from '../identity/PassphraseKeyStore';
import { TrustStore } from '../identity/TrustStore';
import { BleLinkAdapter } from '../ble/BleLinkAdapter';
import { LinkRate, PeerRates } from './LinkRate';
import { PeerConnection, sameIdentityKey } from './PeerConnection';
import { deviceFingerprint } from '../identity/DeviceName';

export interface BleOpenerDeps {
  context: common.UIAbilityContext;
  trustStore: TrustStore;
  passphraseKeyStore: PassphraseKeyStore;
  isBlocked: (deviceId: string) => Promise<boolean>;
  ownName: () => string | null;
  // Index's handleNewConnection, with no address.
  register: (conn: PeerConnection) => void;
  // A BLE link to this peer closed.
  closed: (deviceId: string) => void;
}

export class BleLinkOpener {
  private deps: BleOpenerDeps;
  private rates: PeerRates = new PeerRates();
  private log: (message: string) => void;

  constructor(deps: BleOpenerDeps, log: (message: string) => void = (message: string) => {}) {
    this.deps = deps;
    this.log = log;
  }

  async open(adapter: BleLinkAdapter, identDeviceId: string): Promise<boolean> {
    const d: BleOpenerDeps = this.deps;
    const conn: PeerConnection | null = await PeerConnection.create(adapter, new DeviceIdentity(), d.trustStore, d.context,
      d.isBlocked, d.passphraseKeyStore, d.ownName(), undefined, () => false);
    if (conn === null) {
      this.log(`ble opener: rejected ${deviceFingerprint(identDeviceId)}: no usable handshake`);
      return false;
    }
    adapter.countUnread(() => conn.unreadBytes);
    const why: string | null = await this.refusal(conn, identDeviceId);
    if (why !== null) {
      this.log(`ble opener: rejected ${deviceFingerprint(identDeviceId)}: ${why}`);
      conn.close();
      return false;
    }
    const rate: LinkRate = this.rates.start(conn.peerDeviceId);
    conn.useBleLink(rate);
    conn.onClosed(() => {
      this.rates.remember(conn.peerDeviceId, rate);
      d.closed(conn.peerDeviceId);
    });
    d.register(conn);
    return true;
  }

  // BLE never pairs: only a device already in the trust store gets in, not
  // one a passcode proof would trust now. Null when it may.
  private async refusal(conn: PeerConnection, identDeviceId: string): Promise<string | null> {
    if (!conn.wasAlreadyTrusted) return 'not trusted before';
    if (conn.newlyTrustedViaPassphrase) return 'trusted by passcode';
    if (!sameIdentityKey(conn.peerDeviceId, identDeviceId)) return `handshake is ${deviceFingerprint(conn.peerDeviceId)}`;
    if (!(await this.deps.trustStore.isTrusted(this.deps.context, conn.peerDeviceId))) return 'not trusted now';
    return null;
  }
}
