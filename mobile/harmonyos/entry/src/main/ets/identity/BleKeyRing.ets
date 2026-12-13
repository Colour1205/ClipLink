// This device's BLE keys and its peers' (docs/ble-wire.md §3), as plain
// state that BleKeyStore saves. The rules:
// - this device's newest key is used once every peer whose last handshake
//   named "ble" has acked it, or 7 days after it was made; until then the one
//   before it;
// - a peer's key that differs from the one held becomes current, and the old
//   one is still tried for 8 days;
// - a peer is sent the newest key at each session until it acks that Gen.

import { PeerBleKey } from '../ble/BleBytes';
import { BLE_KEY_BYTES } from '../networking/BleKeyEnvelopes';

export const SWITCH_AFTER_MS: number = 7 * 24 * 3600 * 1000;
export const PREVIOUS_KEPT_MS: number = 8 * 24 * 3600 * 1000;
const MAX_GEN: number = 4294967295;

export interface SelfKey {
  key: number[];
  gen: number;
  madeAt: number;
}

export interface PeerKeyRecord {
  deviceId: string;
  current: number[];
  currentGen: number;
  previous: number[];
  previousGen: number;
  replacedAt: number;
  // The newest of this device's Gens the peer acked; 0 for none.
  ackedGen: number;
  // Its last handshake named "ble".
  hasCap: boolean;
}

export interface BleKeyState {
  self: SelfKey[];
  peers: PeerKeyRecord[];
}

export function emptyKeyState(): BleKeyState {
  return { self: [], peers: [] };
}

function bytesOf(list: number[]): Uint8Array {
  return new Uint8Array(list);
}

function listOf(bytes: Uint8Array): number[] {
  return Array.from(bytes);
}

function sameBytes(a: number[], b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
  return true;
}

function blankPeer(deviceId: string): PeerKeyRecord {
  return {
    deviceId: deviceId, current: [], currentGen: 0, previous: [], previousGen: 0, replacedAt: 0, ackedGen: 0, hasCap: false
  };
}

export class BleKeyRing {
  state: BleKeyState;
  private now: () => number;

  constructor(state: BleKeyState, now: () => number = Date.now) {
    this.state = state;
    this.now = now;
  }

  get newest(): SelfKey | null {
    return this.state.self.length > 0 ? this.state.self[this.state.self.length - 1] : null;
  }

  // Makes the first key if there is none. True when something changed.
  ensureOwn(random: (count: number) => Uint8Array): boolean {
    if (this.newest !== null) return false;
    this.state.self.push({ key: listOf(random(BLE_KEY_BYTES)), gen: 1, madeAt: this.now() });
    return true;
  }

  // A new key at Gen + 1, kept beside the one before it.
  rotate(random: (count: number) => Uint8Array): void {
    const prev: number = this.newest?.gen ?? 0;
    const gen: number = prev >= MAX_GEN ? 1 : prev + 1;
    this.state.self.push({ key: listOf(random(BLE_KEY_BYTES)), gen: gen, madeAt: this.now() });
    if (this.state.self.length > 2) this.state.self = this.state.self.slice(-2);
  }

  // The key this device advertises and signs Ident with.
  ownInUse(): Uint8Array | null {
    const newest: SelfKey | null = this.newest;
    if (newest === null) return null;
    const self: SelfKey[] = this.state.self;
    if (self.length < 2 || this.now() - newest.madeAt >= SWITCH_AFTER_MS) return bytesOf(newest.key);
    const allAcked: boolean = this.state.peers.every((p: PeerKeyRecord) => !p.hasCap || p.ackedGen === newest.gen);
    return bytesOf(allAcked ? newest.key : self[self.length - 2].key);
  }

  private peer(deviceId: string): PeerKeyRecord | undefined {
    return this.state.peers.find((p: PeerKeyRecord) => p.deviceId === deviceId);
  }

  private peerOrNew(deviceId: string): PeerKeyRecord {
    let record: PeerKeyRecord | undefined = this.peer(deviceId);
    if (record === undefined) {
      record = blankPeer(deviceId);
      this.state.peers.push(record);
    }
    return record;
  }

  // Every key a peer may be using, current first, previous while it is kept.
  peerKeys(): PeerBleKey[] {
    const out: PeerBleKey[] = [];
    const at: number = this.now();
    for (const p of this.state.peers) {
      if (p.current.length > 0) out.push({ deviceId: p.deviceId, key: bytesOf(p.current) });
    }
    for (const p of this.state.peers) {
      if (p.previous.length > 0 && at - p.replacedAt < PREVIOUS_KEPT_MS) {
        out.push({ deviceId: p.deviceId, key: bytesOf(p.previous) });
      }
    }
    return out;
  }

  // Both sides hold each other's key: the peer's is here, and it acked one of ours.
  hasBothKeys(deviceId: string): boolean {
    const p: PeerKeyRecord | undefined = this.peer(deviceId);
    return p !== undefined && p.current.length > 0 && p.ackedGen > 0;
  }

  // A valid ble_key from the peer. True when the state changed.
  accept(deviceId: string, key: Uint8Array, gen: number): boolean {
    const p: PeerKeyRecord = this.peerOrNew(deviceId);
    if (p.currentGen === gen && sameBytes(p.current, key)) return false;
    if (p.current.length > 0) {
      p.previous = p.current;
      p.previousGen = p.currentGen;
      p.replacedAt = this.now();
    }
    p.current = listOf(key);
    p.currentGen = gen;
    return true;
  }

  acked(deviceId: string, gen: number): boolean {
    const p: PeerKeyRecord = this.peerOrNew(deviceId);
    if (p.ackedGen === gen) return false;
    p.ackedGen = gen;
    return true;
  }

  noteCap(deviceId: string, hasCap: boolean): boolean {
    const p: PeerKeyRecord = this.peerOrNew(deviceId);
    if (p.hasCap === hasCap) return false;
    p.hasCap = hasCap;
    return true;
  }

  needsSend(deviceId: string): boolean {
    const newest: SelfKey | null = this.newest;
    return newest !== null && (this.peer(deviceId)?.ackedGen ?? 0) !== newest.gen;
  }

  forget(deviceId: string): boolean {
    const before: number = this.state.peers.length;
    this.state.peers = this.state.peers.filter((p: PeerKeyRecord) => p.deviceId !== deviceId);
    return this.state.peers.length !== before;
  }

  // Forgets every peer not in `kept`. True when any went.
  keepOnly(kept: string[]): boolean {
    const before: number = this.state.peers.length;
    this.state.peers = this.state.peers.filter((p: PeerKeyRecord) => kept.includes(p.deviceId));
    return this.state.peers.length !== before;
  }
}
