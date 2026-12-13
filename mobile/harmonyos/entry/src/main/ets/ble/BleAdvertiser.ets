// The peripheral's advert (docs/ble-wire.md §2): legacy and connectable, the
// ClipLink UUID in the advert and the token as service data in the scan
// response; no name, no TX power. The system adds the flags.

import { ble } from '@kit.ConnectivityKit';
import { SERVICE_UUID } from './BleUuids';

// 100 ms, in 0.625 ms slots.
const INTERVAL_SLOTS: number = 160;

function advertisingParams(token: Uint8Array): ble.AdvertisingParams {
  const tokenData: ble.ServiceData = { serviceUuid: SERVICE_UUID, serviceValue: token.slice().buffer as ArrayBuffer };
  return {
    advertisingSettings: { interval: INTERVAL_SLOTS, connectable: true, isExtended: false },
    advertisingData: { serviceUuids: [SERVICE_UUID], manufactureData: [], serviceData: [], includeDeviceName: false },
    advertisingResponse: { serviceUuids: [], manufactureData: [], serviceData: [tokenData], includeDeviceName: false },
  };
}

export class BleAdvertiser {
  private advertisingId: number = -1;
  // Bumped by every start and stop: a start that resolves after a later stop
  // (or start) takes its advert down again at once.
  private generation: number = 0;

  get isRunning(): boolean {
    return this.advertisingId >= 0;
  }

  // Starts with this token, stopping any advert already running first.
  async start(token: Uint8Array): Promise<void> {
    await this.stop();
    const run: number = ++this.generation;
    const id: number = await ble.startAdvertising(advertisingParams(token));
    if (run === this.generation) {
      this.advertisingId = id;
      return;
    }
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
    try {
      await ble.stopAdvertising(id);
    } catch (e) {
      // radio already off - nothing is advertising
    }
  }
}
