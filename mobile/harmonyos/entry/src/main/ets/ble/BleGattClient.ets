// The central's side of one link (docs/ble-wire.md §7): connect to a fresh
// scan result, discover the ClipLink service, ask for MTU 517, subscribe to
// Tx, then write Rx, one operation at a time. A connect gets 6 s
// (docs/ble-v2-plan.md §3.8); the caller retries once.
//
// Rx is written with response (a Write Request), one packet in flight: the
// promise resolves once the peripheral answered. Written without response,
// HarmonyOS dropped packets under a burst while their promises still
// resolved (hilog "GattStatusFromService status: -19"; a 85 KB head on a
// fresh link, the BLE-only field test), and the peer could only close on the
// hole. A refused write is sent again by BleStream under the same sequence.

import { ble, constant } from '@kit.ConnectivityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { RX_UUID, SERVICE_UUID, TX_UUID, sameUuid } from './BleUuids';
import { GattOpQueue } from './GattOpQueue';
import { PacketPipe } from './PacketPipe';
import { DEFAULT_VALUE_BYTES } from './SegmentCodec';

export const CONNECT_TIMEOUT_MS: number = 6000;
const WANTED_MTU: number = 517;
const MTU_OVERHEAD: number = 5;
// The stack was busy with another GATT operation: asked once more.
const MTU_BUSY: number = 2900011;
// A refused Rx write is logged once per this many, not every time.
const REFUSALS_PER_NOTE: number = 50;
// How Rx is written (see above).
export const RX_WRITE_TYPE: ble.GattWriteType = ble.GattWriteType.WRITE;

export class BleGattClient implements PacketPipe {
  private device: ble.GattClientDevice;
  private ops: GattOpQueue = new GattOpQueue();
  private refusals: number = 0;
  private rx: ble.BLECharacteristic | null = null;
  private valueSize: number = DEFAULT_VALUE_BYTES;
  private packetCallback: ((packet: Uint8Array) => void) | null = null;
  private dropCallback: (() => void) | null = null;
  private connectedCallback: (() => void) | null = null;
  // Fails a connect still pending: the link went before it came up.
  private connectFailedCallback: (() => void) | null = null;
  private gone: boolean = false;

  private onState = (change: ble.BLEConnectionChangeState): void => {
    if (change.state === constant.ProfileConnectionState.STATE_CONNECTED) {
      this.connectedCallback?.();
    } else if (change.state === constant.ProfileConnectionState.STATE_DISCONNECTED) {
      this.ended();
    }
  };

  private onChange = (characteristic: ble.BLECharacteristic): void => {
    if (!sameUuid(characteristic.characteristicUuid, TX_UUID)) return;
    this.packetCallback?.(new Uint8Array(characteristic.characteristicValue.slice(0)));
  };

  private onMtu = (mtu: number): void => {
    this.valueSize = Math.max(DEFAULT_VALUE_BYTES, mtu - MTU_OVERHEAD);
    this.note(`ble mtu=${mtu} V=${this.valueSize}`);
  };
  private note: (message: string) => void;

  constructor(deviceId: string, note: (message: string) => void = (message: string) => {}) {
    this.note = note;
    this.device = ble.createGattClientDevice(deviceId);
    this.device.on('BLEConnectionStateChange', this.onState);
    this.device.on('BLECharacteristicChange', this.onChange);
    this.device.on('BLEMtuChange', this.onMtu);
  }

  // Connects and gets the link ready for C1. Throws, with the link closed, on
  // any failure.
  async open(): Promise<void> {
    try {
      await this.connect();
      const service: ble.GattService | undefined = (await this.device.getServices())
        .find((s: ble.GattService) => sameUuid(s.serviceUuid, SERVICE_UUID));
      if (service === undefined) throw new Error('no ClipLink service');
      const rx: ble.BLECharacteristic | undefined = service.characteristics.find((c: ble.BLECharacteristic) => sameUuid(c.characteristicUuid, RX_UUID));
      const tx: ble.BLECharacteristic | undefined = service.characteristics.find((c: ble.BLECharacteristic) => sameUuid(c.characteristicUuid, TX_UUID));
      if (rx === undefined || tx === undefined) throw new Error('ClipLink service incomplete');
      this.rx = rx;
      await this.askMtu();
      await this.ops.run(() => this.device.setCharacteristicChangeNotification(tx, true));
    } catch (e) {
      this.drop();
      throw e as Error;
    }
  }

  send(packet: Uint8Array): Promise<void> {
    const rx: ble.BLECharacteristic | null = this.rx;
    if (rx === null || this.gone) return Promise.reject(new Error('link not open'));
    const value: ble.BLECharacteristic = {
      serviceUuid: rx.serviceUuid, characteristicUuid: rx.characteristicUuid,
      characteristicValue: packet.slice().buffer as ArrayBuffer, descriptors: []
    };
    return this.ops.run(() => this.device.writeCharacteristicValue(value, RX_WRITE_TYPE)).catch((e: Error) => {
      if (this.refusals++ % REFUSALS_PER_NOTE === 0) {
        this.note(`ble write refused code=${(e as BusinessError)?.code ?? -1} (${this.refusals} so far)`);
      }
      throw e;
    });
  }

  valueBytes(): number {
    return this.valueSize;
  }

  onPacket(callback: (packet: Uint8Array) => void): void {
    this.packetCallback = callback;
  }

  onDrop(callback: () => void): void {
    this.dropCallback = callback;
    if (this.gone) callback();
  }

  drop(): void {
    try {
      this.device.disconnect();
    } catch (e) {
      // not connected
    }
    this.ended();
  }

  private connect(): Promise<void> {
    return new Promise<void>((resolve: () => void, reject: (e: Error) => void) => {
      const settle = (error: Error | null): void => {
        clearTimeout(timer);
        this.connectedCallback = null;
        this.connectFailedCallback = null;
        if (error === null) resolve(); else reject(error);
      };
      const timer: number = setTimeout(() => settle(new Error('connect timed out')), CONNECT_TIMEOUT_MS);
      this.connectedCallback = () => settle(null);
      this.connectFailedCallback = () => settle(new Error('connect refused'));
      try {
        this.device.connect();
      } catch (e) {
        settle(e as Error);
      }
    });
  }

  // A refused MTU leaves V at 20; the link still works. The answer may also
  // come only as a BLEMtuChange event.
  private async askMtu(): Promise<void> {
    for (let attempt = 0; attempt < 2; attempt++) {
      try {
        this.onMtu(await this.device.setBLEMtu(WANTED_MTU));
        return;
      } catch (e) {
        const code: number = (e as BusinessError)?.code ?? -1;
        this.note(`ble mtu: setBLEMtu failed code=${code} V=${this.valueSize}`);
        if (code !== MTU_BUSY) return;
      }
    }
  }

  private ended(): void {
    if (this.gone) return;
    this.gone = true;
    this.connectFailedCallback?.();
    try {
      this.device.off('BLEConnectionStateChange', this.onState);
      this.device.off('BLECharacteristicChange', this.onChange);
      this.device.off('BLEMtuChange', this.onMtu);
      this.device.close();
    } catch (e) {
      // closed already
    }
    this.dropCallback?.();
  }
}
