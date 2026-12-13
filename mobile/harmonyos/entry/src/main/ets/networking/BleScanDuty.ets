// When the BLE scan runs (docs/ble-fallback-design.md §1): only while a
// candidate exists; continuously for the first 30 min after one appears, then
// 10 s of every minute until something is found or a link is lost, either of
// which starts the 30 min over.

export const CONTINUOUS_MS: number = 30 * 60000;
export const DUTY_PERIOD_MS: number = 60000;
export const DUTY_WINDOW_MS: number = 10000;

export class BleScanDuty {
  private now: () => number;
  private since: number = -1;

  constructor(now: () => number = Date.now) {
    this.now = now;
  }

  // Whether the scan should be running now. Call it whenever candidates are
  // counted; the 30 min start when the first appears.
  wanted(hasCandidates: boolean): boolean {
    if (!hasCandidates) {
      this.since = -1;
      return false;
    }
    const at: number = this.now();
    if (this.since < 0) this.since = at;
    const elapsed: number = at - this.since;
    if (elapsed < CONTINUOUS_MS) return true;
    return (elapsed - CONTINUOUS_MS) % DUTY_PERIOD_MS < DUTY_WINDOW_MS;
  }

  // A ClipLink advert was seen.
  hit(): void {
    if (this.since >= 0) this.since = this.now();
  }

  // A link was just lost (IP with no standby, or BLE): continuous scanning
  // from now (docs/ble-v2-plan.md §3.8).
  urgent(): void {
    this.since = this.now();
  }
}
