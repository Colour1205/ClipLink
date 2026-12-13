// A byte stream over a PacketPipe: outgoing bytes cut into DATA packets of
// the size V allows right now, incoming packets put back in order by a
// ReorderBuffer, and CLOSE both ways (docs/ble-wire.md §6). No retransmit:
// a gap, a bad packet or too much unread closes the stream, and the layer
// above reconnects.

import { PacketPipe } from './PacketPipe';
import { ReorderBuffer, StreamClose, UNREAD_LIMIT_BYTES } from './ReorderBuffer';
import { CloseReason, SegmentWriter, closePacket } from './SegmentCodec';

// How often a parked gap is checked between packets (wire spec: "on a timer").
const GAP_CHECK_MS: number = 250;

export class BleStream {
  private pipe: PacketPipe;
  private now: () => number;
  private writer: SegmentWriter = new SegmentWriter();
  private reorder: ReorderBuffer;
  private writeChain: Promise<void> = Promise.resolve();
  private sink: ((bytes: Uint8Array) => void) | null = null;
  private held: Uint8Array[] = [];
  private heldBytes: number = 0;
  private readerUnread: () => number = () => 0;
  private endCallbacks: Array<(close: StreamClose) => void> = [];
  private ended: StreamClose | null = null;
  private gapTimer: number = -1;

  constructor(pipe: PacketPipe, now: () => number = Date.now) {
    this.pipe = pipe;
    this.now = now;
    this.reorder = new ReorderBuffer(0, UNREAD_LIMIT_BYTES, () => this.heldBytes + this.readerUnread());
    pipe.onPacket((packet: Uint8Array) => this.receive(packet));
    pipe.onDrop(() => this.finish({ by: 'peer', reason: CloseReason.Normal }));
    this.gapTimer = setInterval(() => this.checkGap(), GAP_CHECK_MS);
  }

  get isEnded(): boolean {
    return this.ended !== null;
  }

  get endedBy(): StreamClose | null {
    return this.ended;
  }

  // Where delivered bytes go, in order. What arrived before is handed over first.
  setSink(sink: (bytes: Uint8Array) => void): void {
    this.sink = sink;
    const held: Uint8Array[] = this.held;
    this.held = [];
    this.heldBytes = 0;
    for (const bytes of held) sink(bytes);
  }

  // How many delivered bytes the reader still holds unread: counted against
  // the 4 MiB limit (docs/ble-wire.md §6).
  setUnread(unread: () => number): void {
    this.readerUnread = unread;
  }

  onEnd(callback: (close: StreamClose) => void): void {
    if (this.ended !== null) {
      callback(this.ended);
      return;
    }
    this.endCallbacks.push(callback);
  }

  // Queues the bytes behind every earlier write. They are copied into packets
  // before this resolves, so the caller may free them afterwards.
  write(bytes: Uint8Array): Promise<void> {
    const current: Promise<void> = this.writeChain.then(() => this.sendAll(bytes));
    this.writeChain = current.catch(() => {});
    return current;
  }

  // Ends the stream from this side: CLOSE with the reason, best effort, then
  // the connection goes.
  close(reason: number = CloseReason.Normal): void {
    if (this.ended !== null) return;
    this.finish({ by: 'self', reason: reason });
  }

  private async sendAll(bytes: Uint8Array): Promise<void> {
    for (let at = 0; at < bytes.length;) {
      if (this.ended !== null) throw new Error('stream closed');
      // V is read again for every packet: it can grow once the MTU exchange ends.
      const packet: Uint8Array = this.writer.next(bytes, at, this.pipe.valueBytes());
      at += packet.length - 1;
      await this.pipe.send(packet);
    }
  }

  private receive(packet: Uint8Array): void {
    if (this.ended !== null) return;
    this.reorder.push(packet, this.now());
    this.deliver();
    this.settle();
  }

  private checkGap(): void {
    if (this.ended !== null) return;
    this.reorder.tick(this.now());
    this.settle();
  }

  private deliver(): void {
    for (const bytes of this.reorder.take()) {
      if (this.sink !== null) {
        this.sink(bytes);
      } else {
        this.held.push(bytes);
        this.heldBytes += bytes.length;
      }
    }
  }

  private settle(): void {
    const close: StreamClose | null = this.reorder.close;
    if (close !== null) this.finish(close);
  }

  private finish(close: StreamClose): void {
    if (this.ended !== null) return;
    this.ended = close;
    clearInterval(this.gapTimer);
    if (close.by === 'self') {
      this.pipe.send(closePacket(close.reason)).catch(() => {}).finally(() => this.pipe.drop());
    } else {
      this.pipe.drop();
    }
    const callbacks: Array<(close: StreamClose) => void> = this.endCallbacks;
    this.endCallbacks = [];
    for (const callback of callbacks) callback(close);
  }
}
