// The 6-byte token in the scan response (docs/ble-wire.md §4):
// salt(3) || HMAC(key in use, "CLB1-adv" || salt)[0..3]. A match is only a
// hint of who advertises; Ident is the check.

import { PeerBleKey, asciiBytes, concatBytes, constantTimeEqual } from './BleBytes';
import { hmacSha256 } from './Sha256';

export const SALT_BYTES: number = 3;
export const TOKEN_BYTES: number = 6;
const LABEL: Uint8Array = asciiBytes('CLB1-adv');

function tag(key: Uint8Array, salt: Uint8Array): Uint8Array {
  return hmacSha256(key, concatBytes([LABEL, salt])).slice(0, TOKEN_BYTES - SALT_BYTES);
}

export function advertToken(key: Uint8Array, salt: Uint8Array): Uint8Array {
  return concatBytes([salt, tag(key, salt)]);
}

export function tokenMatches(token: Uint8Array, key: Uint8Array): boolean {
  if (token.length !== TOKEN_BYTES) return false;
  return constantTimeEqual(tag(key, token.slice(0, SALT_BYTES)), token.slice(SALT_BYTES));
}

// The device whose key made this token, or null.
export function tokenOwner(token: Uint8Array, keys: PeerBleKey[]): string | null {
  for (const candidate of keys) {
    if (tokenMatches(token, candidate.key)) return candidate.deviceId;
  }
  return null;
}

// The token in a ClipLink service-data value, or null (tokenless) when the
// value is not exactly 6 bytes.
export function tokenOf(serviceValue: Uint8Array | null): Uint8Array | null {
  return serviceValue !== null && serviceValue.length === TOKEN_BYTES ? serviceValue : null;
}
