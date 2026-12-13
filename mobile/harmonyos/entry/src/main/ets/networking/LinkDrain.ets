// The standby slot: at most one BLE link per peer beside its IP link
// (docs/ble-v2-plan.md §3.1). A link here is out of the connection map and
// gets no normal traffic. One the keep rule names (a peer with the
// ble-standby cap) stays with no timer, and the watch hook looks at it every
// second (the IP silence rule). Any other closes once its line in flight has
// finished and the IP link has been proven for 30 s, and in any case 60 s
// after the IP link proved itself (docs/ble-fallback-design.md §1). If the IP
// link dies first, the BLE link is handed back to be the active one.

import { STANDBY_TICK_MS } from './StandbySignals';

export const DRAIN_SETTLE_MS: number = 30000;
export const DRAIN_HARD_MS: number = 60000;
const CHECK_EVERY_MS: number = STANDBY_TICK_MS;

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
  private keep: (link: T) => boolean;
  private watcher: ((deviceId: string, link: T) => void) | null = null;

  // keep: the links that stand by with no timer.
  constructor(now: () => number = Date.now, keep: (link: T) => boolean = (link: T) => false) {
    this.now = now;
    this.keep = keep;
  }

  has(deviceId: string): boolean {
    return this.draining.has(deviceId);
  }

  // The link in the slot for this peer, while it is up.
  get(deviceId: string): T | null {
    const drain: Drain<T> | undefined = this.draining.get(deviceId);
    return drain !== undefined && !drain.link.isClosed ? drain.link : null;
  }

  // Called each check with every kept link that is still up.
  watch(callback: (deviceId: string, link: T) => void): void {
    this.watcher = callback;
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
    const kept: Map<string, T> = new Map<string, T>();
    this.draining.forEach((drain: Drain<T>, deviceId: string) => {
      if (drain.link.isClosed) {
        done.push(deviceId);
        return;
      }
      if (this.keep(drain.link)) {
        kept.set(deviceId, drain.link);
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
    // After the sweep: what the watcher does can change the slot.
    kept.forEach((link: T, deviceId: string) => this.watcher?.(deviceId, link));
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
