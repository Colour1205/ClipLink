// The BLE key envelopes (docs/ble-wire.md §3): ble_key carries a device's
// 32-byte key and its Gen, ble_key_ack the Gen received. They go only to a
// peer whose handshake named the "ble" cap.

import { base64Of, bytesOfBase64 } from '../ble/BleBytes';

export const BLE_CAP: string = 'ble';
export const BLE_KEY_TYPE: string = 'ble_key';
export const BLE_KEY_ACK_TYPE: string = 'ble_key_ack';
export const BLE_KEY_BYTES: number = 32;
const MAX_GEN: number = 4294967295;

interface BleKeyPayload {
  Key: string;
  Gen: number;
}

interface BleKeyAckPayload {
  Gen: number;
}

export interface ReceivedBleKey {
  key: Uint8Array;
  gen: number;
}

export function validGen(gen: Object | null | undefined): boolean {
  return typeof gen === 'number' && Number.isInteger(gen) && gen >= 1 && gen <= MAX_GEN;
}

export function bleKeyPayload(key: Uint8Array, gen: number): string {
  const payload: BleKeyPayload = { Key: base64Of(key), Gen: gen };
  return JSON.stringify(payload);
}

export function bleKeyAckPayload(gen: number): string {
  const payload: BleKeyAckPayload = { Gen: gen };
  return JSON.stringify(payload);
}

function decodeKey(text: Object | null | undefined): Uint8Array | null {
  if (typeof text !== 'string') return null;
  const key: Uint8Array | null = bytesOfBase64(text as string);
  return key !== null && key.length === BLE_KEY_BYTES ? key : null;
}

// null for anything the receiver drops without an ack.
export function parseBleKey(payload: string): ReceivedBleKey | null {
  let parsed: BleKeyPayload;
  try {
    parsed = JSON.parse(payload) as BleKeyPayload;
  } catch (e) {
    return null;
  }
  if (parsed === null || typeof parsed !== 'object' || !validGen(parsed.Gen)) return null;
  const key: Uint8Array | null = decodeKey(parsed.Key);
  return key === null ? null : { key: key, gen: parsed.Gen };
}

export function parseBleKeyAck(payload: string): number | null {
  let parsed: BleKeyAckPayload;
  try {
    parsed = JSON.parse(payload) as BleKeyAckPayload;
  } catch (e) {
    return null;
  }
  if (parsed === null || typeof parsed !== 'object' || !validGen(parsed.Gen)) return null;
  return parsed.Gen;
}
