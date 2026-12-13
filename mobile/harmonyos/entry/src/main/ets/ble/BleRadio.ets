// The radio parts BleController switches on and off: the GATT server and the
// advert (peripheral) and the scan (central). The advert gets a fresh salt,
// and so a fresh token, about every 10 min, never while a central is linked
// or still setting up (docs/ble-wire.md §4). Errors (Bluetooth off,
// permission missing) leave the part off and are reported; the next
// evaluation tries again.

import { BleAdvertiser } from './BleAdvertiser';
import { BleGattServer } from './BleGattServer';
import { BleScanner } from './BleScanner';
import { SALT_BYTES, advertToken } from './AdvertToken';
import { RandomBytes } from './IdentExchange';
import { ADVERT_PROBE, CENTRAL_TEST, probeMode } from './BleAdvertProbe';

export const ADVERT_RESTART_MS: number = 10 * 60000;

export class BleRadio {
  readonly server: BleGattServer = new BleGattServer();
  readonly scanner: BleScanner = new BleScanner();
  private advertiser: BleAdvertiser;
  private random: RandomBytes;
  private report: (what: string, e: Error) => void;
  // State changes, for the log.
  private note: (message: string) => void;
  private advertisedAt: number = 0;
  // The last error reported per part: the same one again every evaluation
  // (Bluetooth permission missing, say) is not logged again.
  private lastErrors: Map<string, string> = new Map<string, string>();

  constructor(random: RandomBytes, report: (what: string, e: Error) => void,
    note: (message: string) => void = (message: string) => {}) {
    this.random = random;
    this.report = report;
    this.note = note;
    this.advertiser = new BleAdvertiser(note);
  }

  // ownKey: the key in use, or null for no advert. busy: a dial is under way.
  async advertise(ownKey: Uint8Array | null, busy: boolean): Promise<void> {
    if (ownKey === null || CENTRAL_TEST) {
      if (this.advertiser.isRunning) this.note('ble advert: off');
      await this.advertiser.stop();
      if (this.server.centralCount === 0) this.server.stop();
      return;
    }
    try {
      // Never an advert without the service behind it.
      this.server.start();
    } catch (e) {
      this.failed('advert', e as Error);
      return;
    }
    const mode: number = probeMode();
    const stale: boolean = Date.now() - this.advertisedAt >= ADVERT_RESTART_MS || this.advertiser.mode !== mode;
    const wasRunning: boolean = this.advertiser.isRunning;
    if (wasRunning && (!stale || busy || this.server.busyCount > 0)) return;
    try {
      await this.advertiser.start(advertToken(ownKey, this.random(SALT_BYTES)), mode);
      this.advertisedAt = Date.now();
      this.lastErrors.delete('advert');
      if (!wasRunning) this.note('ble advert: on'); // not at each 10 min token change
    } catch (e) {
      this.failed('advert', e as Error);
    }
  }

  async scan(wanted: boolean): Promise<void> {
    try {
      if (wanted && !ADVERT_PROBE) await this.scanner.start(); else await this.scanner.stop();
      this.lastErrors.delete('scan');
    } catch (e) {
      this.failed('scan', e as Error);
    }
  }

  private failed(part: string, e: Error): void {
    const text: string = `${e?.message ?? e}`;
    if (this.lastErrors.get(part) === text) return;
    this.lastErrors.set(part, text);
    this.report(part, e);
  }

  // Everything off. rebuild: the radio changed, so the scanner is made anew.
  async stop(rebuild: boolean = false): Promise<void> {
    await this.advertiser.stop();
    if (rebuild) await this.scanner.release(); else await this.scanner.stop();
    this.server.stop();
    this.advertisedAt = 0;
  }
}
