// Moves BLE keys over proven sessions, TCP or BLE (docs/ble-wire.md §3):
// sends this device's newest key until the peer acks it, stores and acks the
// peer's, and makes a new key when a peer is removed.

import { BleKeyStore, secureRandom } from '../identity/BleKeyStore';
import { BleKeyRing, PeerKeyRecord, SelfKey } from '../identity/BleKeyRing';
import { deviceFingerprint } from '../identity/DeviceName';
import {
  BLE_CAP, BLE_KEY_ACK_TYPE, BLE_KEY_TYPE, ReceivedBleKey, bleKeyAckPayload, bleKeyPayload, parseBleKey, parseBleKeyAck
} from './BleKeyEnvelopes';

interface KeyEnvelope {
  Type: string;
  Payload: string;
}

export type SendLine = (json: string) => Promise<void>;

function envelope(type: string, payload: string): string {
  const message: KeyEnvelope = { Type: type, Payload: payload };
  return JSON.stringify(message);
}

export function isBleKeyEnvelope(type: string): boolean {
  return type === BLE_KEY_TYPE || type === BLE_KEY_ACK_TYPE;
}

export type TrustCheck = (deviceId: string) => Promise<boolean>;

// Everything here waits for the keys to be read first (BleKeyStore.ready):
// a key acked before it was stored would never be sent again.
export class BleKeyExchange {
  private store: BleKeyStore;
  private changed: () => void;
  private isTrusted: TrustCheck;
  private log: (message: string) => void;

  // changed: told whenever keys or acks changed, so candidates are counted again.
  // isTrusted: whether the device is trusted and not blocked right now.
  // log: what moved and what was dropped; never key bytes.
  constructor(store: BleKeyStore, changed: () => void = () => {},
    isTrusted: TrustCheck = (deviceId: string) => Promise.resolve(true),
    log: (message: string) => void = (message: string) => {}) {
    this.store = store;
    this.changed = changed;
    this.isTrusted = isTrusted;
    this.log = log;
  }

  // A session with the peer proved itself. caps: what its handshake named.
  async sessionProven(deviceId: string, caps: string[], send: SendLine): Promise<void> {
    if (!(await this.usable(deviceId, 'session'))) return;
    const hasCap: boolean = caps.includes(BLE_CAP);
    if (await this.store.change((ring: BleKeyRing) => ring.noteCap(deviceId, hasCap))) this.changed();
    let sent: string = 'nothing to send';
    if (hasCap && this.store.ring.needsSend(deviceId)) {
      const gen: number | null = await this.sendNewest(send);
      if (gen !== null) sent = `sent gen=${gen}`;
    }
    this.log(`ble keys ${deviceFingerprint(deviceId)}: cap=${hasCap} ${sent} ackedGen=${this.ackedGen(deviceId)}`);
  }

  // A key or an ack from a device no longer trusted (removed while its link
  // closes) is ignored, so it can't bring its record back.
  async handle(type: string, payload: string, deviceId: string, send: SendLine): Promise<void> {
    if (!(await this.usable(deviceId, type))) return;
    const who: string = deviceFingerprint(deviceId);
    if (type === BLE_KEY_TYPE) {
      const received: ReceivedBleKey | null = parseBleKey(payload);
      if (received === null) {
        this.log(`ble keys ${who}: dropped ${type}: unparsable`);
        return;
      }
      this.log(`ble keys ${who}: got key gen=${received.gen}`);
      if (await this.store.change((ring: BleKeyRing) => ring.accept(deviceId, received.key, received.gen))) this.changed();
      // Stored now, or the same as the one stored: only then is it acked.
      await send(envelope(BLE_KEY_ACK_TYPE, bleKeyAckPayload(received.gen)));
    } else if (type === BLE_KEY_ACK_TYPE) {
      const gen: number | null = parseBleKeyAck(payload);
      if (gen === null) {
        this.log(`ble keys ${who}: dropped ${type}: unparsable`);
        return;
      }
      this.log(`ble keys ${who}: got ack gen=${gen}`);
      if (await this.store.change((ring: BleKeyRing) => ring.acked(deviceId, gen))) this.changed();
    }
  }

  // The peer was removed or blocked: its keys go, and the rest get a new key
  // from this device. sendTo: the links to peers that named the cap, the
  // removed one left out; read once the new key is stored.
  async peerRemoved(deviceId: string, sendTo: () => SendLine[]): Promise<void> {
    if (!(await this.store.ready())) return;
    await this.store.change((ring: BleKeyRing) => {
      ring.forget(deviceId);
      ring.rotate(secureRandom);
      return true;
    });
    this.changed();
    for (const send of sendTo()) {
      await this.sendNewest(send).catch((e: Error) => { this.log(`ble keys: send failed ${e?.message ?? e}`); });
    }
  }

  // Once the keys are read: records of devices no longer trusted (removed
  // while the keys were not in memory) go, and a new own key with them, as
  // peerRemoved would have done. It reaches the rest at their next session.
  // True when any record went.
  async keepOnly(trusted: string[]): Promise<boolean> {
    if (!(await this.store.ready())) return false;
    const pruned: boolean = await this.store.change((ring: BleKeyRing) => ring.keepOnly(trusted) && this.rotated(ring));
    if (pruned) this.changed();
    return pruned;
  }

  // Keys are read and the device is trusted now; otherwise logs why `what` was dropped.
  private async usable(deviceId: string, what: string): Promise<boolean> {
    if (!(await this.store.ready())) {
      this.log(`ble keys ${deviceFingerprint(deviceId)}: dropped ${what}: notReady`);
      return false;
    }
    if (!(await this.isTrusted(deviceId))) {
      this.log(`ble keys ${deviceFingerprint(deviceId)}: dropped ${what}: untrusted`);
      return false;
    }
    return true;
  }

  private ackedGen(deviceId: string): number {
    const p: PeerKeyRecord | undefined = this.store.ring.state.peers.find((r: PeerKeyRecord) => r.deviceId === deviceId);
    return p === undefined ? 0 : p.ackedGen;
  }

  private rotated(ring: BleKeyRing): boolean {
    ring.rotate(secureRandom);
    return true;
  }

  // The Gen sent, or null when there is no key.
  private async sendNewest(send: SendLine): Promise<number | null> {
    const newest: SelfKey | null = this.store.ring.newest;
    if (newest === null) return null;
    await send(envelope(BLE_KEY_TYPE, bleKeyPayload(new Uint8Array(newest.key), newest.gen)));
    return newest.gen;
  }
}
