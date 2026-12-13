// The segment layer under a BLE stream (docs/ble-wire.md §6). Every Rx write
// and Tx notification is header(1) || payload. Header bits 7..6 are the type,
// bits 5..0 a DATA packet's sequence number, mod 64.

export const SEQ_MODULO: number = 64;
// The largest value V the segment size is taken from, and V before the MTU
// exchange has ended.
export const MAX_VALUE_BYTES: number = 512;
export const DEFAULT_VALUE_BYTES: number = 20;

const TYPE_DATA: number = 0x00;
const TYPE_CLOSE: number = 0x80;
const TYPE_MASK: number = 0xc0;
const SEQ_MASK: number = 0x3f;

export enum CloseReason {
  Normal = 0,
  Gap = 1,
  Window = 2,
  Overflow = 3,
  Ident = 4,
  BadPacket = 5,
}

// The most stream bytes one packet carries when the platform takes V bytes.
export function payloadMax(v: number): number {
  return Math.min(v, MAX_VALUE_BYTES) - 1;
}

export function closePacket(reason: number): Uint8Array {
  return new Uint8Array([TYPE_CLOSE, reason]);
}

// Cuts outgoing stream bytes into DATA packets and counts their sequence.
// One per direction per connection.
export class SegmentWriter {
  private seq: number;

  constructor(firstSeq: number = 0) {
    this.seq = firstSeq % SEQ_MODULO;
  }

  get nextSeq(): number {
    return this.seq;
  }

  // The packet holding data[offset..], at most payloadMax(v) of it. V is read
  // again before each packet, so the caller passes it each time. Never empty.
  next(data: Uint8Array, offset: number, v: number): Uint8Array {
    const size: number = Math.min(payloadMax(v), data.length - offset);
    if (size <= 0) throw new Error('no stream bytes left for a DATA packet');
    const packet: Uint8Array = new Uint8Array(1 + size);
    packet[0] = TYPE_DATA | this.seq;
    packet.set(data.subarray(offset, offset + size), 1);
    this.seq = (this.seq + 1) % SEQ_MODULO;
    return packet;
  }

  // All of data at one V.
  packets(data: Uint8Array, v: number): Uint8Array[] {
    const out: Uint8Array[] = [];
    for (let at = 0; at < data.length; at += payloadMax(v)) out.push(this.next(data, at, v));
    return out;
  }
}

export type SegmentKind = 'data' | 'close' | 'ignore' | 'empty';

export interface Segment {
  kind: SegmentKind;
  // DATA only.
  seq: number;
  payload: Uint8Array;
  // CLOSE only: the reason byte, 0 when there is none.
  reason: number;
}

const NO_BYTES: Uint8Array = new Uint8Array(0);

export function decodeSegment(packet: Uint8Array): Segment {
  if (packet.length === 0) return { kind: 'empty', seq: 0, payload: NO_BYTES, reason: 0 };
  const type: number = packet[0] & TYPE_MASK;
  if (type === TYPE_DATA) {
    return { kind: 'data', seq: packet[0] & SEQ_MASK, payload: packet.subarray(1), reason: 0 };
  }
  if (type === TYPE_CLOSE) {
    return { kind: 'close', seq: 0, payload: NO_BYTES, reason: packet.length > 1 ? packet[1] : CloseReason.Normal };
  }
  return { kind: 'ignore', seq: 0, payload: NO_BYTES, reason: 0 };
}
