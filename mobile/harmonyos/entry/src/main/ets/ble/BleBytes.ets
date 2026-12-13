// Small byte helpers shared by the BLE pieces.

export function concatBytes(parts: Uint8Array[]): Uint8Array {
  let total: number = 0;
  for (const part of parts) total += part.length;
  const out: Uint8Array = new Uint8Array(total);
  let at: number = 0;
  for (const part of parts) {
    out.set(part, at);
    at += part.length;
  }
  return out;
}

// An ASCII label's bytes ("CLB1-adv" and the like).
export function asciiBytes(text: string): Uint8Array {
  const out: Uint8Array = new Uint8Array(text.length);
  for (let i = 0; i < text.length; i++) out[i] = text.charCodeAt(i) & 0x7f;
  return out;
}

// Compares in time that depends only on the lengths, for MACs.
export function constantTimeEqual(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  let diff: number = 0;
  for (let i = 0; i < a.length; i++) diff |= a[i] ^ b[i];
  return diff === 0;
}

// One trusted peer's BLE key: what a token or an Ident MAC is checked
// against. A peer can have two (current and previous, docs/ble-wire.md §3),
// each its own PeerBleKey with the same deviceId.
export interface PeerBleKey {
  deviceId: string;
  key: Uint8Array;
}
