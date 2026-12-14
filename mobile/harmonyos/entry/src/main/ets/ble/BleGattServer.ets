// The peripheral's GATT server (docs/ble-wire.md §1, §7): the ClipLink service
// with Rx (written with or without response) and Tx (notify, with its CCCD), every
// attribute open. State is kept per central, by deviceId, and each central is
// notified on its own, never all subscribers. A central counts as ClipLink's
// only once it touches the service, so other centrals linked to this phone (a
// watch, say) are never seen or kicked here.

import { ble, constant } from '@kit.ConnectivityKit';
import { CCCD_UUID, RX_UUID, SERVICE_UUID, TX_UUID, sameUuid } from './BleUuids';
import { GattOpQueue } from './GattOpQueue';
import { PacketPipe } from './PacketPipe';
import { DEFAULT_VALUE_BYTES } from './SegmentCodec';

// V is the negotiated ATT MTU less this (docs/ble-wire.md §6).
const MTU_OVERHEAD: number = 5;
const GATT_SUCCESS: number = 0;
const NOTIFY_BIT: number = 0x01;
// ATT "Read Not Permitted": nothing in the service is readable but the CCCD.
const READ_NOT_PERMITTED: number = 0x02;
// An MTU exchange this recent, before the central touched the service, is
// taken as its own: a central exchanges MTU before it subscribes.
const MTU_FRESH_MS: number = 5000;
// Bounds what a central can queue before Ident attaches its reader.
const MAX_EARLY_PACKETS: number = 16;
// A connection that has not touched the service yet counts as a central still
// setting up (uncached discovery can take seconds) for this long; after that
// it is someone else's (a watch, say) and no longer holds the advert still.
const SETUP_GRACE_MS: number = 30000;

function txCharacteristic(): ble.BLECharacteristic {
  const cccd: ble.BLEDescriptor = {
    serviceUuid: SERVICE_UUID, characteristicUuid: TX_UUID, descriptorUuid: CCCD_UUID,
    descriptorValue: new Uint8Array([0, 0]).buffer as ArrayBuffer, permissions: { read: true, write: true }
  };
  return {
    serviceUuid: SERVICE_UUID, characteristicUuid: TX_UUID, characteristicValue: new ArrayBuffer(1),
    descriptors: [cccd],
    properties: { write: false, writeNoResponse: false, read: false, notify: true, indicate: false }, permissions: { read: true, write: true }
  };
}

function rxCharacteristic(): ble.BLECharacteristic {
  return {
    serviceUuid: SERVICE_UUID, characteristicUuid: RX_UUID, characteristicValue: new ArrayBuffer(1),
    descriptors: [],
    properties: { write: true, writeNoResponse: true, read: false, notify: false, indicate: false }, permissions: { read: true, write: true }
  };
}

// One central's link, as the segment layer sees it.
export class ServerPipe implements PacketPipe {
  readonly deviceId: string;
  // V; set from the MTU exchange.
  valueSize: number = DEFAULT_VALUE_BYTES;
  mtuKnown: boolean = false;
  readonly subscribed: Promise<boolean>;
  private resolveSubscribed: (yes: boolean) => void = () => {};
  private server: BleGattServer;
  private packetCallback: ((packet: Uint8Array) => void) | null = null;
  private early: Uint8Array[] = [];
  private dropCallback: (() => void) | null = null;
  private gone: boolean = false;

  constructor(deviceId: string, server: BleGattServer) {
    this.deviceId = deviceId;
    this.server = server;
    this.subscribed = new Promise<boolean>((resolve: (yes: boolean) => void) => { this.resolveSubscribed = resolve; });
  }

  send(packet: Uint8Array): Promise<void> {
    if (this.gone) return Promise.reject(new Error('central gone'));
    return this.server.notify(this.deviceId, packet);
  }

  valueBytes(): number {
    return this.valueSize;
  }

  // Packets that came before the reader attached are handed over in order.
  onPacket(callback: (packet: Uint8Array) => void): void {
    this.packetCallback = callback;
    const early: Uint8Array[] = this.early;
    this.early = [];
    early.forEach((packet: Uint8Array) => callback(packet));
  }

  onDrop(callback: () => void): void {
    this.dropCallback = callback;
    if (this.gone) callback();
  }

  drop(): void {
    this.server.kick(this.deviceId);
  }

  received(packet: Uint8Array): void {
    if (this.packetCallback === null) {
      if (this.early.length < MAX_EARLY_PACKETS) this.early.push(packet);
      return;
    }
    this.packetCallback(packet);
  }

  subscribe(yes: boolean): void {
    this.resolveSubscribed(yes);
  }

  // The central left: called once.
  ended(): void {
    if (this.gone) return;
    this.gone = true;
    this.resolveSubscribed(false);
    this.dropCallback?.();
  }
}

export class BleGattServer {
  private server: ble.GattServer | null = null;
  private pipes: Map<string, ServerPipe> = new Map<string, ServerPipe>();
  private ops: GattOpQueue = new GattOpQueue();
  private centralCallback: ((pipe: ServerPipe) => void) | null = null;

  private onWrite = (request: ble.CharacteristicWriteRequest): void => {
    if (!sameUuid(request.serviceUuid, SERVICE_UUID) || !sameUuid(request.characteristicUuid, RX_UUID)) return;
    if (request.needRsp) this.respond(request.deviceId, request.transId, request.offset, new ArrayBuffer(0));
    this.pipeFor(request.deviceId).received(new Uint8Array(request.value.slice(0)));
  };

  private onDescriptorWrite = (request: ble.DescriptorWriteRequest): void => {
    if (!sameUuid(request.serviceUuid, SERVICE_UUID) || !sameUuid(request.descriptorUuid, CCCD_UUID)) return;
    if (request.needRsp) this.respond(request.deviceId, request.transId, request.offset, request.value);
    const value: Uint8Array = new Uint8Array(request.value);
    this.pipeFor(request.deviceId).subscribe(value.length > 0 && (value[0] & NOTIFY_BIT) !== 0);
  };

  private onCharacteristicRead = (request: ble.CharacteristicReadRequest): void => {
    if (!sameUuid(request.serviceUuid, SERVICE_UUID)) return;
    this.respond(request.deviceId, request.transId, request.offset, new ArrayBuffer(0), READ_NOT_PERMITTED);
  };

  private onDescriptorRead = (request: ble.DescriptorReadRequest): void => {
    if (!sameUuid(request.serviceUuid, SERVICE_UUID)) return;
    this.respond(request.deviceId, request.transId, request.offset, new Uint8Array([0, 0]).buffer as ArrayBuffer);
  };

  private onConnectionState = (change: ble.BLEConnectionChangeState): void => {
    if (change.state === constant.ProfileConnectionState.STATE_CONNECTED) {
      this.connectedAt.set(change.deviceId, Date.now());
      return;
    }
    if (change.state !== constant.ProfileConnectionState.STATE_DISCONNECTED) return;
    this.connectedAt.delete(change.deviceId);
    const pipe: ServerPipe | undefined = this.pipes.get(change.deviceId);
    this.pipes.delete(change.deviceId);
    pipe?.ended();
  };

  // Every connection the server saw come up, by deviceId: when it did.
  private connectedAt: Map<string, number> = new Map<string, number>();
  private lastMtu: number = 0;
  private lastMtuAt: number = 0;

  // The server's MTU event names no central (TEST on two centrals at once):
  // it goes to the ones still without an MTU, which are the ones just
  // connected, and to the next one to touch the service soon after.
  private onMtu = (mtu: number): void => {
    this.lastMtu = mtu;
    this.lastMtuAt = Date.now();
    this.pipes.forEach((pipe: ServerPipe) => {
      if (pipe.mtuKnown) return;
      pipe.mtuKnown = true;
      pipe.valueSize = Math.max(DEFAULT_VALUE_BYTES, mtu - MTU_OVERHEAD);
    });
  };

  get isRunning(): boolean {
    return this.server !== null;
  }

  // Centrals currently linked through the service.
  get centralCount(): number {
    return this.pipes.size;
  }

  // Centrals linked through the service, plus connections still setting up
  // that may be ClipLink centrals: the advert holds still while any exist
  // (docs/ble-wire.md §4).
  get busyCount(): number {
    const now: number = Date.now();
    let settingUp: number = 0;
    this.connectedAt.forEach((at: number, deviceId: string) => {
      if (!this.pipes.has(deviceId) && now - at < SETUP_GRACE_MS) settingUp++;
    });
    return this.pipes.size + settingUp;
  }

  // A central touched the service for the first time.
  onCentral(callback: (pipe: ServerPipe) => void): void {
    this.centralCallback = callback;
  }

  start(): void {
    if (this.server !== null) return;
    const server: ble.GattServer = ble.createGattServer();
    try {
      server.addService({ serviceUuid: SERVICE_UUID, isPrimary: true, characteristics: [rxCharacteristic(), txCharacteristic()] });
    } catch (e) {
      server.close();
      throw e as Error;
    }
    server.on('characteristicWrite', this.onWrite);
    server.on('descriptorWrite', this.onDescriptorWrite);
    server.on('characteristicRead', this.onCharacteristicRead);
    server.on('descriptorRead', this.onDescriptorRead);
    server.on('connectionStateChange', this.onConnectionState);
    server.on('BLEMtuChange', this.onMtu);
    this.server = server;
  }

  stop(): void {
    const server: ble.GattServer | null = this.server;
    if (server === null) return;
    this.server = null;
    this.pipes.forEach((pipe: ServerPipe) => {
      this.disconnectQuietly(server, pipe.deviceId);
      pipe.ended();
    });
    this.pipes.clear();
    this.connectedAt.clear();
    try {
      server.removeService(SERVICE_UUID);
      server.close();
    } catch (e) {
      // radio already off
    }
  }

  notify(deviceId: string, packet: Uint8Array): Promise<void> {
    const server: ble.GattServer | null = this.server;
    if (server === null) return Promise.reject(new Error('server stopped'));
    const value: ble.NotifyCharacteristic = {
      serviceUuid: SERVICE_UUID, characteristicUuid: TX_UUID, characteristicValue: packet.slice().buffer as ArrayBuffer, confirm: false
    };
    return this.ops.run(() => server.notifyCharacteristicChanged(deviceId, value));
  }

  // Stops serving the central and drops its link (API 26 and later).
  kick(deviceId: string): void {
    const pipe: ServerPipe | undefined = this.pipes.get(deviceId);
    this.pipes.delete(deviceId);
    if (this.server !== null) this.disconnectQuietly(this.server, deviceId);
    pipe?.ended();
  }

  private pipeFor(deviceId: string): ServerPipe {
    let pipe: ServerPipe | undefined = this.pipes.get(deviceId);
    if (pipe === undefined) {
      pipe = new ServerPipe(deviceId, this);
      if (this.lastMtu > 0 && Date.now() - this.lastMtuAt < MTU_FRESH_MS) {
        pipe.mtuKnown = true;
        pipe.valueSize = Math.max(DEFAULT_VALUE_BYTES, this.lastMtu - MTU_OVERHEAD);
      }
      this.pipes.set(deviceId, pipe);
      this.centralCallback?.(pipe);
    }
    return pipe;
  }

  private respond(deviceId: string, transId: number, offset: number, value: ArrayBuffer,
    status: number = GATT_SUCCESS): void {
    try {
      this.server?.sendResponse({ deviceId: deviceId, transId: transId, status: status, offset: offset, value: value });
    } catch (e) {
      // the central left meanwhile
    }
  }

  private disconnectQuietly(server: ble.GattServer, deviceId: string): void {
    try {
      server.disconnect(deviceId);
    } catch (e) {
      // gone already
    }
  }
}
