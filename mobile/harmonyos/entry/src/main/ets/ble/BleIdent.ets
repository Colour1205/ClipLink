// Ident, the first bytes of a BLE stream in each direction
// (docs/ble-wire.md §5). Fixed lengths, so a reader takes exactly that many
// bytes:
//   C1 central     01 || Nc(16)
//   P1 peripheral  02 || Np(16) || HMAC(K_p, "CLB1-p" || Nc || Np)[0..16]
//   C2 central     03 || HMAC(K_c, "CLB1-c" || Np || Nc)[0..16]
//   P2 peripheral  04

import { PeerBleKey, asciiBytes, concatBytes, constantTimeEqual } from './BleBytes';
import { hmacSha256 } from './Sha256';

export const NONCE_BYTES: number = 16;
const MAC_BYTES: number = 16;
export const C1_LENGTH: number = 1 + NONCE_BYTES;
export const P1_LENGTH: number = 1 + NONCE_BYTES + MAC_BYTES;
export const C2_LENGTH: number = 1 + MAC_BYTES;
export const P2_LENGTH: number = 1;
// Each step's limit (docs/ble-wire.md §5, "Timeouts").
export const IDENT_STEP_TIMEOUT_MS: number = 5000;

const C1_TYPE: number = 0x01;
const P1_TYPE: number = 0x02;
const C2_TYPE: number = 0x03;
const P2_TYPE: number = 0x04;
const PERIPHERAL_LABEL: Uint8Array = asciiBytes('CLB1-p');
const CENTRAL_LABEL: Uint8Array = asciiBytes('CLB1-c');

function peripheralMac(key: Uint8Array, nc: Uint8Array, np: Uint8Array): Uint8Array {
  return hmacSha256(key, concatBytes([PERIPHERAL_LABEL, nc, np])).slice(0, MAC_BYTES);
}

function centralMac(key: Uint8Array, np: Uint8Array, nc: Uint8Array): Uint8Array {
  return hmacSha256(key, concatBytes([CENTRAL_LABEL, np, nc])).slice(0, MAC_BYTES);
}

function typed(type: number, parts: Uint8Array[]): Uint8Array {
  return concatBytes([new Uint8Array([type])].concat(parts));
}

// The first key of `keys` whose MAC matches, as its device id, or null.
function macOwner(mac: Uint8Array, keys: PeerBleKey[], macOf: (key: Uint8Array) => Uint8Array): string | null {
  for (const candidate of keys) {
    if (constantTimeEqual(macOf(candidate.key), mac)) return candidate.deviceId;
  }
  return null;
}

export function buildC1(nc: Uint8Array): Uint8Array {
  return typed(C1_TYPE, [nc]);
}

export function buildP1(kp: Uint8Array, nc: Uint8Array, np: Uint8Array): Uint8Array {
  return typed(P1_TYPE, [np, peripheralMac(kp, nc, np)]);
}

export function buildC2(kc: Uint8Array, np: Uint8Array, nc: Uint8Array): Uint8Array {
  return typed(C2_TYPE, [centralMac(kc, np, nc)]);
}

export function buildP2(): Uint8Array {
  return new Uint8Array([P2_TYPE]);
}

// The peripheral reads Nc from C1, or null when it is no C1.
export function readC1(c1: Uint8Array): Uint8Array | null {
  if (c1.length !== C1_LENGTH || c1[0] !== C1_TYPE) return null;
  return c1.slice(1);
}

// What the central learns from P1: the peripheral's nonce and who it is.
export interface P1Result {
  np: Uint8Array;
  deviceId: string;
}

// The central checks P1 against every key it holds (token-matched peer first),
// or gets null: wrong type, or a MAC that matches no key.
export function readP1(p1: Uint8Array, nc: Uint8Array, keys: PeerBleKey[]): P1Result | null {
  if (p1.length !== P1_LENGTH || p1[0] !== P1_TYPE) return null;
  const np: Uint8Array = p1.slice(1, 1 + NONCE_BYTES);
  const owner: string | null = macOwner(p1.slice(1 + NONCE_BYTES), keys,
    (key: Uint8Array) => peripheralMac(key, nc, np));
  return owner === null ? null : { np: np, deviceId: owner };
}

// The peripheral checks C2 the same way: the central's device id, or null.
export function readC2(c2: Uint8Array, np: Uint8Array, nc: Uint8Array, keys: PeerBleKey[]): string | null {
  if (c2.length !== C2_LENGTH || c2[0] !== C2_TYPE) return null;
  return macOwner(c2.slice(1), keys, (key: Uint8Array) => centralMac(key, np, nc));
}

export function isP2(p2: Uint8Array): boolean {
  return p2.length === P2_LENGTH && p2[0] === P2_TYPE;
}
