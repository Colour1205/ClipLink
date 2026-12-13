// A BLE link's outbox (docs/ble-fallback-design.md §5): two lanes and one
// line in flight. The live lane (entries, deletes, unpair, key envelopes,
// pings) always goes first, so fresh text waits for at most the line in
// flight, never for a backlog of history replies on the history lane.

export type OutboxLane = 'live' | 'history';

// Writes one line and gives the bytes it put on the link.
export type OutboxJob = () => Promise<number>;

interface Waiting {
  job: OutboxJob;
  resolve: () => void;
  reject: (e: Error) => void;
}

export class LinkOutbox {
  private live: Waiting[] = [];
  private history: Waiting[] = [];
  private busy: boolean = false;
  private closed: boolean = false;
  private onSent: (bytes: number, ms: number) => void;
  private now: () => number;

  // onSent: a line of `bytes` took `ms` (for LinkRate).
  constructor(onSent: (bytes: number, ms: number) => void, now: () => number = Date.now) {
    this.onSent = onSent;
    this.now = now;
  }

  get waiting(): number {
    return this.live.length + this.history.length;
  }

  // Nothing waiting and no line in flight.
  get idle(): boolean {
    return !this.busy && this.waiting === 0;
  }

  push(lane: OutboxLane, job: OutboxJob): Promise<void> {
    if (this.closed) return Promise.reject(new Error('link closed'));
    return new Promise<void>((resolve: () => void, reject: (e: Error) => void) => {
      const item: Waiting = { job: job, resolve: resolve, reject: reject };
      if (lane === 'live') this.live.push(item); else this.history.push(item);
      this.pump();
    });
  }

  // Drops what waits; the line in flight finishes or fails on its own.
  close(): void {
    this.closed = true;
    const dropped: Waiting[] = this.live.concat(this.history);
    this.live = [];
    this.history = [];
    for (const item of dropped) item.reject(new Error('link closed'));
  }

  private pump(): void {
    if (this.busy || this.closed) return;
    const item: Waiting | undefined = this.live.length > 0 ? this.live.shift() : this.history.shift();
    if (item === undefined) return;
    this.busy = true;
    const started: number = this.now();
    item.job().then((bytes: number) => {
      this.onSent(bytes, this.now() - started);
      item.resolve();
    }, (e: Error) => {
      item.reject(e);
    }).finally(() => {
      this.busy = false;
      this.pump();
    });
  }
}
