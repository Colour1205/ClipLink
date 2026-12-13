// The receiving side of the segment layer (docs/ble-wire.md §6, "Receiver"):
// delivers DATA in sequence order, parks up to 8 early segments, and closes
// on a gap over 2 s, a segment outside the window, more than 4 MiB unread or
// a bad packet. No sockets or timers in here: the caller passes the time, and
// calls tick on a timer of its own. Bytes count as unread until the reader
// above takes them in: the caller says how many it still holds (`unread`).

import { CloseReason, SEQ_MODULO, Segment, decodeSegment } from './SegmentCodec';

export const PARK_WINDOW: number = 8;
export const GAP_LIMIT_MS: number = 2000;
export const UNREAD_LIMIT_BYTES: number = 4 * 1024 * 1024;

export type CloseBy = 'self' | 'peer';

export interface StreamClose {
  by: CloseBy;
  reason: number;
}

export class ReorderBuffer {
  private expected: number;
  private parked: Map<number, Uint8Array> = new Map<number, Uint8Array>();
  private parkedBytes: number = 0;
  // When the gap timer started, or -1 when nothing is parked.
  private gapSince: number = -1;
  private delivered: Uint8Array[] = [];
  private deliveredBytes: number = 0;
  private ended: StreamClose | null = null;
  private limitBytes: number;
  private unread: () => number;

  // unread: the delivered bytes the reader above still holds unread.
  constructor(next: number = 0, limitBytes: number = UNREAD_LIMIT_BYTES, unread: () => number = () => 0) {
    this.expected = next % SEQ_MODULO;
    this.limitBytes = limitBytes;
    this.unread = unread;
  }

  get next(): number {
    return this.expected;
  }

  // How the stream ended, or null while it is open. A 'self' close is one the
  // caller still has to send (closePacket) before it drops the link.
  get close(): StreamClose | null {
    return this.ended;
  }

  // Delivered and not yet read, plus parked (docs/ble-wire.md §6, reason 3).
  get unreadBytes(): number {
    return this.deliveredBytes + this.unread() + this.parkedBytes;
  }

  // The bytes delivered in order since the last call. They stay readable
  // after a close.
  take(): Uint8Array[] {
    const out: Uint8Array[] = this.delivered;
    this.delivered = [];
    this.deliveredBytes = 0;
    return out;
  }

  // Checks the gap timer. Call it on a timer; push calls it too.
  tick(nowMs: number): void {
    if (this.ended === null && this.gapSince >= 0 && nowMs - this.gapSince > GAP_LIMIT_MS) {
      this.end('self', CloseReason.Gap);
    }
  }

  push(packet: Uint8Array, nowMs: number): void {
    this.tick(nowMs);
    if (this.ended !== null) return;
    const segment: Segment = decodeSegment(packet);
    if (segment.kind === 'empty') {
      this.end('self', CloseReason.BadPacket);
    } else if (segment.kind === 'close') {
      this.end('peer', segment.reason);
    } else if (segment.kind === 'data') {
      this.onData(segment, nowMs);
    }
  }

  private onData(segment: Segment, nowMs: number): void {
    // A DATA packet with no payload is a bad packet too: senders never make one.
    if (segment.payload.length === 0) {
      this.end('self', CloseReason.BadPacket);
      return;
    }
    const d: number = (segment.seq - this.expected + SEQ_MODULO) % SEQ_MODULO;
    if (d === 0) {
      this.deliverInOrder(segment.payload, nowMs);
    } else if (d <= PARK_WINDOW && !this.parked.has(segment.seq)) {
      if (this.parked.size === 0) this.gapSince = nowMs;
      this.parked.set(segment.seq, segment.payload.slice());
      this.parkedBytes += segment.payload.length;
    } else {
      this.end('self', CloseReason.Window);
      return;
    }
    if (this.unreadBytes > this.limitBytes) this.end('self', CloseReason.Overflow);
  }

  private deliverInOrder(payload: Uint8Array, nowMs: number): void {
    this.deliver(payload.slice());
    let parked: Uint8Array | undefined = this.parked.get(this.expected);
    while (parked !== undefined) {
      this.parked.delete(this.expected);
      this.parkedBytes -= parked.length;
      this.deliver(parked);
      parked = this.parked.get(this.expected);
    }
    this.gapSince = this.parked.size > 0 ? nowMs : -1;
  }

  private deliver(payload: Uint8Array): void {
    this.delivered.push(payload);
    this.deliveredBytes += payload.length;
    this.expected = (this.expected + 1) % SEQ_MODULO;
  }

  private end(by: CloseBy, reason: number): void {
    this.ended = { by: by, reason: reason };
    this.parked.clear();
    this.parkedBytes = 0;
    this.gapSince = -1;
  }
}
