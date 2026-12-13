// Debug builds link over Bluetooth only, so the BLE fallback can be
// field-tested without turning Wi-Fi off (the phone's debug relay needs it):
// no IP peer link is dialled, and one that comes in is closed before its
// handshake. Release builds are untouched. Beacons still go out and are
// still heard; they just never become a link.

import BuildProfile from 'BuildProfile';

// The switch, read here only. Index passes it to its IpLinkGate; tests make
// their own gate with whatever they need.
export const BLUETOOTH_ONLY: boolean = BuildProfile.DEBUG;

// A refused peer is logged at most this often.
export const REFUSAL_LOG_EVERY_MS: number = 60000;

export class IpLinkGate {
  readonly bluetoothOnly: boolean;
  private log: (message: string) => void;
  private now: () => number;
  private lastLogged: Map<string, number> = new Map<string, number>();

  constructor(bluetoothOnly: boolean, log: (message: string) => void, now: () => number = Date.now) {
    this.bluetoothOnly = bluetoothOnly;
    this.log = log;
    this.now = now;
  }

  // The one startup line, when the switch is on.
  announce(): void {
    if (this.bluetoothOnly) this.log('ble debug: Bluetooth only - IP peer links are off');
  }

  // Whether an IP link with `peer` (a fingerprint or an address) may go
  // ahead. `how`: what was refused, for the log line.
  allows(peer: string, how: string): boolean {
    if (!this.bluetoothOnly) return true;
    const at: number = this.now();
    const last: number | undefined = this.lastLogged.get(peer);
    if (last === undefined || at - last >= REFUSAL_LOG_EVERY_MS) {
      this.lastLogged.set(peer, at);
      this.log(`ble debug: ${how} ${peer} refused - Bluetooth only`);
    }
    return false;
  }
}
