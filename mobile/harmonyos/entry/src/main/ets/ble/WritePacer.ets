// Spaces a central's Rx writes. HarmonyOS takes writes without response as
// fast as they come and drops them once the controller is full: in the
// sim-loss field test a 90 KB history_head went out at about 600 packets a
// second, each answered "status -19", and the PC saw holes in the sequence.
// One packet every RX_WRITE_GAP_MS is about 34 KB/s at V = 512, more than the
// PC's notifications carried the other way. An idle link sends at once.

export const RX_WRITE_GAP_MS: number = 15;

function pause(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void) => { setTimeout(resolve, ms); });
}

export class WritePacer {
  private gapMs: number;
  private now: () => number;
  private sleep: (ms: number) => Promise<void>;
  private nextAt: number = 0;

  constructor(gapMs: number = RX_WRITE_GAP_MS, now: () => number = Date.now,
    sleep: (ms: number) => Promise<void> = pause) {
    this.gapMs = gapMs;
    this.now = now;
    this.sleep = sleep;
  }

  // Resolves when the next write may go. One caller at a time.
  async wait(): Promise<void> {
    const at: number = this.now();
    if (at < this.nextAt) await this.sleep(this.nextAt - at);
    this.nextAt = Math.max(at, this.nextAt) + this.gapMs;
  }
}
