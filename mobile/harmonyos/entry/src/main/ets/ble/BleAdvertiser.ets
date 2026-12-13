// The peripheral's advert (docs/ble-wire.md §2): legacy and connectable, the
// ClipLink UUID in the advert and the token as service data in the scan
// response; no name, no TX power. The system adds the flags.

import { ble } from '@kit.ConnectivityKit';
import { SERVICE_UUID } from './BleUuids';

// 100 ms, in 0.625 ms slots.
const INTERVAL_SLOTS: number = 160;

function advertData(): ble.AdvertiseData {
  return { serviceUuids: [SERVICE_UUID], manufactureData: [], serviceData: [], includeDeviceName: false };
}

function responseData(token: Uint8Array): ble.AdvertiseData {
  const tokenData: ble.ServiceData = { serviceUuid: SERVICE_UUID, serviceValue: token.slice().buffer as ArrayBuffer };
  return { serviceUuids: [], manufactureData: [], serviceData: [tokenData], includeDeviceName: false };
}

function advertisingParams(token: Uint8Array): ble.AdvertisingParams {
  return {
    advertisingSettings: { interval: INTERVAL_SLOTS, connectable: true, isExtended: false },
    advertisingData: advertData(),
    advertisingResponse: responseData(token),
  };
}

const STATE_NAMES: string[] = ['?', 'started', 'enabled', 'disabled', 'stopped'];

export class BleAdvertiser {
  private advertisingId: number = -1;
  // State changes the system reports, and our own starts and stops, for the log.
  private note: (message: string) => void;
  private listening: boolean = false;
  private onState: (info: ble.AdvertisingStateChangeInfo) => void =
    (info: ble.AdvertisingStateChangeInfo): void => {
      this.note(`ble advert ${info.advertisingId}: ${STATE_NAMES[info.state as number] ?? `${info.state as number}`}`);
    };

  constructor(note: (message: string) => void = (message: string) => {}) {
    this.note = note;
  }
  // Bumped by every start and stop: a start that resolves after a later stop
  // (or start) takes its advert down again at once.
  private generation: number = 0;

  get isRunning(): boolean {
    return this.advertisingId >= 0;
  }

  // Starts with this token, stopping any advert already running first.
  async start(token: Uint8Array): Promise<void> {
    await this.stop();
    this.listen();
    const run: number = ++this.generation;
    const id: number = await ble.startAdvertising(advertisingParams(token));
    if (run === this.generation) {
      this.advertisingId = id;
      this.note(`ble advert ${id}: start resolved`);
      return;
    }
    this.note(`ble advert ${id}: superseded while starting - stopped`);
    try {
      await ble.stopAdvertising(id);
    } catch (e) {
      // radio already off - nothing is advertising
    }
  }

  async stop(): Promise<void> {
    this.generation++;
    const id: number = this.advertisingId;
    if (id < 0) return;
    this.advertisingId = -1;
    this.note(`ble advert ${id}: stop`);
    try {
      await ble.stopAdvertising(id);
    } catch (e) {
      // radio already off - nothing is advertising
    }
  }

  private listen(): void {
    if (this.listening) return;
    try {
      ble.on('advertisingStateChange', this.onState);
      this.listening = true;
    } catch (e) {
      this.note(`ble advert: no state events (${(e as Error)?.message ?? e})`);
    }
  }
}
