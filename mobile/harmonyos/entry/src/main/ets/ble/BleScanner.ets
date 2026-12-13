// The central's scan (docs/ble-fallback-design.md §1): filtered on the
// ClipLink UUID, low latency while it runs; BleController decides when.
// Each connectable result is reported with its token, or none.

import { ble } from '@kit.ConnectivityKit';
import { SERVICE_UUID } from './BleUuids';
import { tokenInRaw, tokenInServiceData } from './AdvertParse';

export interface BleSighting {
  deviceId: string;
  token: Uint8Array | null;
  at: number;
}

export class BleScanner {
  private scanner: ble.BleScanner | null = null;
  private running: boolean = false;
  private sightingCallback: ((sighting: BleSighting) => void) | null = null;
  private onReport = (report: ble.ScanReport): void => {
    if (report.reportType === ble.ScanReportType.ON_LOST) return;
    for (const result of report.scanResult) this.report(result);
  };

  get isRunning(): boolean {
    return this.running;
  }

  onSighting(callback: (sighting: BleSighting) => void): void {
    this.sightingCallback = callback;
  }

  async start(): Promise<void> {
    if (this.running) return;
    if (this.scanner === null) {
      this.scanner = ble.createBleScanner();
      this.scanner.on('BLEDeviceFind', this.onReport);
    }
    // Running from here on, so a stop while startScan is pending stops it.
    this.running = true;
    const filter: ble.ScanFilter = { serviceUuid: SERVICE_UUID };
    const options: ble.ScanOptions = {
      interval: 0, dutyMode: ble.ScanDuty.SCAN_MODE_LOW_LATENCY, matchMode: ble.MatchMode.MATCH_MODE_AGGRESSIVE
    };
    const scanner: ble.BleScanner = this.scanner;
    try {
      await scanner.startScan([filter], options);
    } catch (e) {
      this.running = false;
      throw e as Error;
    }
    if (!this.running) await this.stopQuietly(scanner);
  }

  async stop(): Promise<void> {
    if (!this.running || this.scanner === null) return;
    this.running = false;
    await this.stopQuietly(this.scanner);
  }

  private async stopQuietly(scanner: ble.BleScanner): Promise<void> {
    try {
      await scanner.stopScan();
    } catch (e) {
      // radio already off - nothing is scanning
    }
  }

  // Stops and lets the scanner go: a radio change builds a new one.
  async release(): Promise<void> {
    await this.stop();
    try {
      this.scanner?.off('BLEDeviceFind', this.onReport);
    } catch (e) {
      // never subscribed
    }
    this.scanner = null;
  }

  private report(result: ble.ScanResult): void {
    if (!result.connectable) return;
    const token: Uint8Array | null = tokenInServiceData(result.serviceDataMap) ?? tokenInRaw(new Uint8Array(result.data));
    this.sightingCallback?.({ deviceId: result.deviceId, token: token, at: Date.now() });
  }
}
