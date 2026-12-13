// BLE retry rules (docs/ble-fallback-design.md §1, ble-wire.md §5):
// - only Ident and handshake failures count against a peer; a connect error
//   is retried once at once, and only a second one in a row counts;
// - after 3 counted failures the peer waits 60 s, and 5 min after each one
//   past that, until a link works;
// - an address whose Ident failed, or a tokenless address already tried, is
//   left alone for 2 min.

export const BACKOFF_AFTER: number = 3;
export const FIRST_BACKOFF_MS: number = 60000;
export const LATER_BACKOFF_MS: number = 5 * 60000;
export const ADDRESS_QUIET_MS: number = 2 * 60000;

export class BleBackoff {
  private now: () => number;
  private failures: Map<string, number> = new Map<string, number>();
  private until: Map<string, number> = new Map<string, number>();
  private connectErrors: Map<string, number> = new Map<string, number>();
  private quietAddresses: Map<string, number> = new Map<string, number>();

  constructor(now: () => number = Date.now) {
    this.now = now;
  }

  isBackedOff(deviceId: string): boolean {
    return (this.until.get(deviceId) ?? 0) > this.now();
  }

  // Ident or the handshake failed with this peer.
  countFailure(deviceId: string): void {
    const count: number = (this.failures.get(deviceId) ?? 0) + 1;
    this.failures.set(deviceId, count);
    if (count >= BACKOFF_AFTER) {
      this.until.set(deviceId, this.now() + (count === BACKOFF_AFTER ? FIRST_BACKOFF_MS : LATER_BACKOFF_MS));
    }
  }

  // A connect error: true when it should be tried again right away.
  connectFailed(deviceId: string): boolean {
    const count: number = (this.connectErrors.get(deviceId) ?? 0) + 1;
    if (count === 1) {
      this.connectErrors.set(deviceId, count);
      return true;
    }
    this.connectErrors.delete(deviceId);
    this.countFailure(deviceId);
    return false;
  }

  // The radio connection worked: the next connect error is a first again.
  connectWorked(deviceId: string): void {
    this.connectErrors.delete(deviceId);
  }

  // A link came up: the slate is clean.
  succeeded(deviceId: string): void {
    this.failures.delete(deviceId);
    this.until.delete(deviceId);
    this.connectErrors.delete(deviceId);
  }

  quietAddress(address: string): void {
    this.quietAddresses.set(address, this.now() + ADDRESS_QUIET_MS);
  }

  isAddressQuiet(address: string): boolean {
    const until: number | undefined = this.quietAddresses.get(address);
    if (until === undefined) return false;
    if (until > this.now()) return true;
    this.quietAddresses.delete(address);
    return false;
  }
}
