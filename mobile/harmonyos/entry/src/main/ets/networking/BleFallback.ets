// When a trusted peer becomes a BLE candidate (docs/ble-fallback-design.md
// §1): it has had no link for 20 s, counted from engine start or its last
// disconnect. A peer whose IP link dies within 60 s of its BLE link closing
// may go back to BLE at once.

export const CANDIDATE_QUIET_MS: number = 20000;
export const HYSTERESIS_MS: number = 60000;

export class BleFallback {
  private now: () => number;
  private startedAt: number = -1;
  // Since when each unlinked peer has had no link.
  private unlinkedSince: Map<string, number> = new Map<string, number>();
  private linked: Set<string> = new Set<string>();
  private bleClosedAt: Map<string, number> = new Map<string, number>();

  constructor(now: () => number = Date.now) {
    this.now = now;
  }

  start(): void {
    this.startedAt = this.now();
    this.unlinkedSince.clear();
  }

  // The peer has a link in the connection map, of any kind.
  linkUp(deviceId: string): void {
    this.linked.add(deviceId);
    this.unlinkedSince.delete(deviceId);
  }

  // Its last link left the map. ble: that link was a BLE one.
  linkDown(deviceId: string, ble: boolean): void {
    this.linked.delete(deviceId);
    const at: number = this.now();
    if (ble) {
      this.bleClosedAt.set(deviceId, at);
      this.unlinkedSince.set(deviceId, at);
      return;
    }
    const bleClosed: number | undefined = this.bleClosedAt.get(deviceId);
    const soon: boolean = bleClosed !== undefined && at - bleClosed <= HYSTERESIS_MS;
    this.unlinkedSince.set(deviceId, soon ? at - CANDIDATE_QUIET_MS : at);
  }

  // A BLE link to it closed, whether or not it was the active one.
  bleClosed(deviceId: string): void {
    this.bleClosedAt.set(deviceId, this.now());
  }

  // An IP dial to it found nobody: its clock runs from now if none was running.
  // Since start() a clock is always running (from engine start), so then this
  // changes nothing.
  ipFailed(deviceId: string): void {
    if (this.startedAt >= 0 || this.linked.has(deviceId) || this.unlinkedSince.has(deviceId)) return;
    this.unlinkedSince.set(deviceId, this.now());
  }

  // Unlinked long enough. Other conditions (keys, trust, backoff) are the caller's.
  isQuiet(deviceId: string): boolean {
    if (this.startedAt < 0 || this.linked.has(deviceId)) return false;
    const since: number = this.unlinkedSince.get(deviceId) ?? this.startedAt;
    return this.now() - since >= CANDIDATE_QUIET_MS;
  }

  // For the log: time left until it is quiet; 0 once it is, -1 while linked or stopped.
  quietLeftMs(deviceId: string): number {
    if (this.startedAt < 0 || this.linked.has(deviceId)) return -1;
    const since: number = this.unlinkedSince.get(deviceId) ?? this.startedAt;
    return Math.max(0, CANDIDATE_QUIET_MS - (this.now() - since));
  }
}
