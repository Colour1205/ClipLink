// Moves BLE keys over proven sessions, TCP or BLE (docs/ble-wire.md §3):
// sends this device's newest key until the peer acks it, stores and acks the
// peer's, and makes a new key when a peer is removed.

import { BleKeyStore, secureRandom } from '../identity/BleKeyStore';
import { BleKeyRing, SelfKey } from '../identity/BleKeyRing';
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

export class BleKeyExchange {
  private store: BleKeyStore;
  private changed: () => void;

  // changed: told whenever keys or acks changed, so candidates are counted again.
  constructor(store: BleKeyStore, changed: () => void = () => {}) {
    this.store = store;
    this.changed = changed;
  }

  // A session with the peer proved itself. caps: what its handshake named.
  async sessionProven(deviceId: string, caps: string[], send: SendLine): Promise<void> {
    const hasCap: boolean = caps.includes(BLE_CAP);
    if (await this.store.change((ring: BleKeyRing) => ring.noteCap(deviceId, hasCap))) this.changed();
    if (hasCap && this.store.ring.needsSend(deviceId)) await this.sendNewest(send);
  }

  async handle(type: string, payload: string, deviceId: string, send: SendLine): Promise<void> {
    if (type === BLE_KEY_TYPE) {
      const received: ReceivedBleKey | null = parseBleKey(payload);
      if (received === null) return;
      if (await this.store.change((ring: BleKeyRing) => ring.accept(deviceId, received.key, received.gen))) this.changed();
      await send(envelope(BLE_KEY_ACK_TYPE, bleKeyAckPayload(received.gen)));
    } else if (type === BLE_KEY_ACK_TYPE) {
      const gen: number | null = parseBleKeyAck(payload);
      if (gen === null) return;
      if (await this.store.change((ring: BleKeyRing) => ring.acked(deviceId, gen))) this.changed();
    }
  }

  // The peer was removed or blocked: its keys go, and the rest get a new key
  // from this device. sendTo: the links to peers that named the cap.
  async peerRemoved(deviceId: string, sendTo: SendLine[]): Promise<void> {
    if (!this.store.isLoaded) return;
    await this.store.change((ring: BleKeyRing) => {
      ring.forget(deviceId);
      ring.rotate(secureRandom);
      return true;
    });
    this.changed();
    for (const send of sendTo) await this.sendNewest(send).catch(() => {});
  }

  private async sendNewest(send: SendLine): Promise<void> {
    const newest: SelfKey | null = this.store.ring.newest;
    if (newest === null) return;
    await send(envelope(BLE_KEY_TYPE, bleKeyPayload(new Uint8Array(newest.key), newest.gen)));
  }
}
