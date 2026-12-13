// A link's measured send rate and the image cap that follows from it
// (docs/ble-fallback-design.md §5): cap = clamp(rate x 40 s / 1.8,
// 128 KiB, 2 MiB). The rate is an EWMA over lines of 16 KB or more; until one
// is measured the cap is 1 MiB, or what the last rate measured for this peer
// in this app run gives.

export const START_CAP_BYTES: number = 1024 * 1024;
export const MIN_CAP_BYTES: number = 128 * 1024;
export const MAX_CAP_BYTES: number = 2 * 1024 * 1024;
export const MEASURED_LINE_BYTES: number = 16 * 1024;
const SECONDS_PER_LINE: number = 40;
const HEADROOM: number = 1.8;
const EWMA_WEIGHT: number = 0.3;

export class LinkRate {
  // Bytes per second, or -1 while nothing is measured.
  private bytesPerSecond: number;

  constructor(startRate: number = -1) {
    this.bytesPerSecond = startRate;
  }

  get rate(): number {
    return this.bytesPerSecond;
  }

  // A line of `bytes` took `ms` to send. Short lines say more about latency
  // than throughput and are left out.
  add(bytes: number, ms: number): void {
    if (bytes < MEASURED_LINE_BYTES || ms <= 0) return;
    const sample: number = bytes * 1000 / ms;
    this.bytesPerSecond = this.bytesPerSecond < 0 ? sample
      : this.bytesPerSecond + EWMA_WEIGHT * (sample - this.bytesPerSecond);
  }

  get capBytes(): number {
    if (this.bytesPerSecond < 0) return START_CAP_BYTES;
    const cap: number = Math.floor(this.bytesPerSecond * SECONDS_PER_LINE / HEADROOM);
    return Math.max(MIN_CAP_BYTES, Math.min(MAX_CAP_BYTES, cap));
  }
}

// The last rate measured per peer in this app run, so the next BLE link to
// that peer starts from it.
export class PeerRates {
  private rates: Map<string, number> = new Map<string, number>();

  start(deviceId: string): LinkRate {
    return new LinkRate(this.rates.get(deviceId) ?? -1);
  }

  remember(deviceId: string, rate: LinkRate): void {
    if (rate.rate >= 0) this.rates.set(deviceId, rate.rate);
  }
}
