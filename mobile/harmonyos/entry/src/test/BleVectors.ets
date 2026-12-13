// docs/ble-vectors.json, typed, for the BLE tests (see BleVectorsData.ets).

import { BLE_VECTORS_JSON } from './BleVectorsData';

export interface UuidVectors {
  service: string;
  rx: string;
  tx: string;
  cccd: string;
  service_le_hex: string;
}

export interface AdvertVectors {
  key: string;
  salt: string;
  hmac_input: string;
  token: string;
  primary: string;
  scan_response: string;
  service_data_value: string;
  non_matching_key: string;
}

export interface IdentVectors {
  k_peripheral: string;
  k_central: string;
  k_stranger: string;
  nc: string;
  np: string;
  c1: string;
  p1: string;
  c2: string;
  p2: string;
  p1_with_stranger_key: string;
  c2_with_stranger_key: string;
  central_stream_bytes: string;
  peripheral_stream_bytes: string;
}

export interface EncodeVector {
  name: string;
  v: number;
  first_seq: number;
  data: string;
  packets: string[];
  next_seq: number;
}

export interface DecodeVector {
  packet: string;
  kind: string;
  seq?: number;
  payload?: string;
  reason?: number;
}

export interface ReorderStep {
  t_ms: number;
  packet: string;
}

export interface CloseVector {
  by: string;
  reason: number;
}

export interface ReorderExpect {
  delivered: string;
  next: number;
  close: CloseVector | null;
}

export interface ReorderVector {
  name: string;
  next: number;
  steps: ReorderStep[];
  tick_ms: number | null;
  expect: ReorderExpect;
}

export interface SegmentVectors {
  segment_payload_max: Record<string, number>;
  encode: EncodeVector[];
  close: Record<string, string>;
  decode: DecodeVector[];
  reorder: ReorderVector[];
}

export interface BleKeyVectors {
  key: string;
  envelope_payload: string;
  ack_payload: string;
}

export interface StandbyLimits {
  heartbeat_ms: number;
  ip_silence_ms: number;
  standby_tick_ms: number;
  dual_send_max_line_bytes: number;
}

export interface StandbyVectors {
  cap: string;
  session_key: string;
  tag_prefix: string;
  tag_input: string;
  tag: string;
  other_session_key: string;
  other_tag: string;
  ip_lost_payload: string;
  ip_lost_line: string;
  limits: StandbyLimits;
}

export interface BleVectors {
  uuids: UuidVectors;
  advert: AdvertVectors;
  ident: IdentVectors;
  ble_key: BleKeyVectors;
  segments: SegmentVectors;
  standby: StandbyVectors;
}

export const VECTORS: BleVectors = JSON.parse(BLE_VECTORS_JSON) as BleVectors;

export function fromHex(hex: string): Uint8Array {
  const out: Uint8Array = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i++) out[i] = parseInt(hex.substring(i * 2, i * 2 + 2), 16);
  return out;
}

export function toHex(bytes: Uint8Array): string {
  let out: string = '';
  for (let i = 0; i < bytes.length; i++) out += (bytes[i] < 16 ? '0' : '') + bytes[i].toString(16);
  return out;
}

export function joinHex(parts: Uint8Array[]): string {
  return parts.map((part: Uint8Array) => toHex(part)).join('');
}
