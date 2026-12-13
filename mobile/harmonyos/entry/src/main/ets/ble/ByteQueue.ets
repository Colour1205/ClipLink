// Stream bytes waiting to be read a fixed count at a time: Ident's messages
// have fixed lengths (docs/ble-wire.md §5), and packet edges never line up
// with them. One reader at a time.

interface Waiter {
  count: number;
  resolve: (bytes: Uint8Array | null) => void;
  timer: number;
}

export class ByteQueue {
  private parts: Uint8Array[] = [];
  private size: number = 0;
  private waiter: Waiter | null = null;
  private ended: boolean = false;

  get length(): number {
    return this.size;
  }

  push(bytes: Uint8Array): void {
    if (this.ended || bytes.length === 0) return;
    this.parts.push(bytes);
    this.size += bytes.length;
    this.serve();
  }

  // No more bytes will come: a waiting read gets null.
  end(): void {
    this.ended = true;
    this.finish(null);
  }

  // Exactly `count` bytes, or null when the stream ends or `timeoutMs` passes first.
  read(count: number, timeoutMs: number): Promise<Uint8Array | null> {
    if (this.waiter !== null) return Promise.reject(new Error('one read at a time'));
    return new Promise<Uint8Array | null>((resolve: (bytes: Uint8Array | null) => void) => {
      const timer: number = setTimeout(() => this.finish(null), timeoutMs);
      this.waiter = { count: count, resolve: resolve, timer: timer };
      this.serve();
      if (this.ended) this.finish(null);
    });
  }

  // Everything still held, and nothing after: the reader is done with this queue.
  takeRest(): Uint8Array[] {
    const rest: Uint8Array[] = this.parts;
    this.parts = [];
    this.size = 0;
    this.ended = true;
    return rest;
  }

  private serve(): void {
    if (this.waiter === null || this.size < this.waiter.count) return;
    this.finish(this.takeBytes(this.waiter.count));
  }

  private finish(bytes: Uint8Array | null): void {
    const waiter: Waiter | null = this.waiter;
    if (waiter === null) return;
    this.waiter = null;
    clearTimeout(waiter.timer);
    waiter.resolve(bytes);
  }

  private takeBytes(count: number): Uint8Array {
    const out: Uint8Array = new Uint8Array(count);
    let at: number = 0;
    while (at < count) {
      const part: Uint8Array = this.parts[0];
      const used: number = Math.min(part.length, count - at);
      out.set(part.subarray(0, used), at);
      at += used;
      if (used === part.length) this.parts.shift(); else this.parts[0] = part.subarray(used);
    }
    this.size -= count;
    return out;
  }
}
