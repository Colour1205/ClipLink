// How often a central dials an advert with no readable token
// (docs/ble-fallback-design.md §1): who it is shows only in Ident, so a
// stranger advertising the ClipLink UUID from rotating addresses could keep
// the central busy. On top of the 2 min per address (BleBackoff): one such
// dial per TOKENLESS_EVERY_MS overall, and none while a candidate's token was
// seen in the last TOKEN_FIRST_MS, so token-matched dials go first.

export const TOKENLESS_EVERY_MS: number = 10000;
export const TOKEN_FIRST_MS: number = 10000;

export class TokenlessBudget {
  private now: () => number;
  private lastDial: number = -Infinity;
  private lastToken: number = -Infinity;

  constructor(now: () => number = Date.now) {
    this.now = now;
  }

  // A candidate's token was seen.
  tokenSeen(): void {
    this.lastToken = this.now();
  }

  // True, and counted, when a tokenless dial may start now.
  take(): boolean {
    const at: number = this.now();
    if (at - this.lastToken < TOKEN_FIRST_MS || at - this.lastDial < TOKENLESS_EVERY_MS) return false;
    this.lastDial = at;
    return true;
  }
}
