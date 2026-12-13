// Runs Ident (docs/ble-wire.md §5) as the first bytes of a BleStream, for
// either role, and says which trusted device is at the other end. A failure
// or timeout closes the stream with reason 4. What arrives after the last
// Ident message stays in the queue for the ClipLink handshake.

import { PeerBleKey } from './BleBytes';
import {
  C1_LENGTH, C2_LENGTH, IDENT_STEP_TIMEOUT_MS, NONCE_BYTES, P1Result, P1_LENGTH, P2_LENGTH,
  buildC1, buildC2, buildP1, buildP2, isP2, readC1, readC2, readP1
} from './BleIdent';
import { BleStream } from './BleStream';
import { ByteQueue } from './ByteQueue';
import { CloseReason } from './SegmentCodec';
import { withTimeout } from './Timeout';

export type RandomBytes = (count: number) => Uint8Array;

// What Ident needs from this device: its key in use and its trusted peers'
// keys (current and previous), the likeliest first.
export interface IdentKeys {
  own: Uint8Array;
  peers: PeerBleKey[];
}

// How far the central's Ident got: the trusted device whose key P1 matched,
// if any. A replayed token makes the central dial a stranger, whose P1
// matches nobody: that failure says nothing about the peer the token named.
export class IdentProgress {
  matched: string | null = null;
}

function fail(stream: BleStream): null {
  stream.close(CloseReason.Ident);
  return null;
}

// The central's half: C1, then P1 checked, then C2, then P2.
export async function identAsCentral(stream: BleStream, queue: ByteQueue, keys: IdentKeys,
  random: RandomBytes, progress: IdentProgress = new IdentProgress()): Promise<string | null> {
  const nc: Uint8Array = random(NONCE_BYTES);
  await stream.write(buildC1(nc));
  const p1: Uint8Array | null = await queue.read(P1_LENGTH, IDENT_STEP_TIMEOUT_MS);
  const found: P1Result | null = p1 === null ? null : readP1(p1, nc, keys.peers);
  if (found === null) return fail(stream);
  progress.matched = found.deviceId;
  await stream.write(buildC2(keys.own, found.np, nc));
  const p2: Uint8Array | null = await queue.read(P2_LENGTH, IDENT_STEP_TIMEOUT_MS);
  if (p2 === null || !isP2(p2)) return fail(stream);
  return found.deviceId;
}

// The peripheral's half: C1, then P1 once the central subscribed to Tx, then
// a good C2, then P2. All of it within limitMs (IDENT_STEP_TIMEOUT_MS) of the
// connection: a central that never subscribes is closed out too.
export async function identAsPeripheral(stream: BleStream, queue: ByteQueue, keys: IdentKeys,
  random: RandomBytes, subscribed: Promise<boolean>, now: () => number = Date.now,
  limitMs: number = IDENT_STEP_TIMEOUT_MS): Promise<string | null> {
  const deadline: number = now() + limitMs;
  const subscribedInTime: Promise<boolean> = withTimeout(subscribed, limitMs, false);
  const c1: Uint8Array | null = await queue.read(C1_LENGTH, limitMs);
  const nc: Uint8Array | null = c1 === null ? null : readC1(c1);
  if (nc === null) return fail(stream);
  if (!(await subscribedInTime)) return fail(stream);
  const np: Uint8Array = random(NONCE_BYTES);
  await stream.write(buildP1(keys.own, nc, np));
  const c2: Uint8Array | null = await queue.read(C2_LENGTH, Math.max(1, deadline - now()));
  const deviceId: string | null = c2 === null ? null : readC2(c2, np, nc, keys.peers);
  if (deviceId === null) return fail(stream);
  await stream.write(buildP2());
  return deviceId;
}
