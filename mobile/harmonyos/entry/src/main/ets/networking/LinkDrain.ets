// BLE links an IP link has replaced (docs/ble-fallback-design.md §1, Back to
// IP). A replaced link is out of the connection map and gets no new lines.
// It closes once its line in flight has finished and the IP link has been
// proven for 30 s, and in any case 60 s after the IP link proved itself. If
// the IP link dies first, the BLE link is handed back to be the active one.

export const DRAIN_SETTLE_MS: number = 30000;
export const DRAIN_HARD_MS: number = 60000;
const CHECK_EVERY_MS: number = 1000;

export interface DrainingLink {
  readonly isIdle: boolean;
  readonly isClosed: boolean;
  close(): void;
}

interface Drain<T extends DrainingLink> {
  link: T;
  // When the IP link that replaced it proved itself; -1 not yet.
  provenAt: number;
}

export class LinkDrain<T extends DrainingLink> {
  private draining: Map<string, Drain<T>> = new Map<string, Drain<T>>();
  private now: () => number;
  private timer: number = -1;

  constructor(now: () => number = Date.now) {
    this.now = now;
  }

  has(deviceId: string): boolean {
    return this.draining.has(deviceId);
  }

  // `link` was replaced by an IP link to the same peer. One that was already
  // draining for it goes now.
  drain(deviceId: string, link: T): void {
    const old: Drain<T> | undefined = this.draining.get(deviceId);
    if (old !== undefined && old.link !== link) old.link.close();
    this.draining.set(deviceId, { link: link, provenAt: -1 });
    this.schedule();
  }

  // The IP link that replaced it proved itself: the clocks start.
  ipProven(deviceId: string): void {
    const drain: Drain<T> | undefined = this.draining.get(deviceId);
    if (drain !== undefined && drain.provenAt < 0) drain.provenAt = this.now();
  }

  // The IP link died: the draining link, if it is still up, to be active again.
  takeBack(deviceId: string): T | null {
    const drain: Drain<T> | undefined = this.draining.get(deviceId);
    this.draining.delete(deviceId);
    this.schedule();
    return drain !== undefined && !drain.link.isClosed ? drain.link : null;
  }

  // The link closed on its own.
  forget(link: T): void {
    this.draining.forEach((drain: Drain<T>, deviceId: string) => {
      if (drain.link === link) this.draining.delete(deviceId);
    });
    this.schedule();
  }

  closeAll(): void {
    this.draining.forEach((drain: Drain<T>) => drain.link.close());
    this.draining.clear();
    this.schedule();
  }

  // Closes what is due. Runs on its own timer; public for the tests.
  check(): void {
    const at: number = this.now();
    const done: string[] = [];
    this.draining.forEach((drain: Drain<T>, deviceId: string) => {
      if (drain.link.isClosed) {
        done.push(deviceId);
        return;
      }
      if (drain.provenAt < 0) return;
      const up: number = at - drain.provenAt;
      if (up >= DRAIN_HARD_MS || (up >= DRAIN_SETTLE_MS && drain.link.isIdle)) {
        drain.link.close();
        done.push(deviceId);
      }
    });
    for (const deviceId of done) this.draining.delete(deviceId);
    this.schedule();
  }

  private schedule(): void {
    if (this.draining.size > 0 && this.timer === -1) {
      this.timer = setInterval(() => this.check(), CHECK_EVERY_MS);
    } else if (this.draining.size === 0 && this.timer !== -1) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }
}
