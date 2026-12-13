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

// UTF-8 of a string, written out here rather than with util.TextEncoder so the
// host tests (whose runtime stubs it) see the real bytes. Lone surrogates
// become U+FFFD, as TextEncoder does.
export function utf8Bytes(text: string): Uint8Array {
  const out: number[] = [];
  for (let i = 0; i < text.length; i++) {
    let code: number = text.charCodeAt(i);
    if (code >= 0xd800 && code <= 0xdbff && i + 1 < text.length) {
      const low: number = text.charCodeAt(i + 1);
      if (low >= 0xdc00 && low <= 0xdfff) {
        code = 0x10000 + ((code - 0xd800) << 10) + (low - 0xdc00);
        i++;
      }
    }
    if (code >= 0xd800 && code <= 0xdfff) code = 0xfffd;
    if (code < 0x80) {
      out.push(code);
    } else if (code < 0x800) {
      out.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
    } else if (code < 0x10000) {
      out.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
    } else {
      out.push(0xf0 | (code >> 18), 0x80 | ((code >> 12) & 0x3f), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
    }
  }
  return new Uint8Array(out);
}

const BASE64_ALPHABET: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

// Standard padded Base64, for the small keys in BLE key envelopes.
export function base64Of(bytes: Uint8Array): string {
  let out: string = '';
  for (let i = 0; i < bytes.length; i += 3) {
    const n: number = (bytes[i] << 16) | ((bytes[i + 1] ?? 0) << 8) | (bytes[i + 2] ?? 0);
    out += BASE64_ALPHABET.charAt((n >> 18) & 63) + BASE64_ALPHABET.charAt((n >> 12) & 63);
    out += i + 1 < bytes.length ? BASE64_ALPHABET.charAt((n >> 6) & 63) : '=';
    out += i + 2 < bytes.length ? BASE64_ALPHABET.charAt(n & 63) : '=';
  }
  return out;
}

// The bytes of standard padded Base64, or null for anything else.
export function bytesOfBase64(text: string): Uint8Array | null {
  if (text.length % 4 !== 0) return null;
  const pad: number = text.endsWith('==') ? 2 : text.endsWith('=') ? 1 : 0;
  const out: Uint8Array = new Uint8Array(text.length / 4 * 3 - pad);
  let at: number = 0;
  for (let i = 0; i < text.length; i += 4) {
    let n: number = 0;
    for (let j = 0; j < 4; j++) {
      const c: string = text.charAt(i + j);
      const v: number = c === '=' && i + 4 === text.length && j >= 4 - pad ? 0 : BASE64_ALPHABET.indexOf(c);
      if (v < 0) return null;
      n = (n << 6) | v;
    }
    for (let k = 2; k >= 0 && at < out.length; k--) out[at++] = (n >> (k * 8)) & 0xff;
  }
  return out;
}
