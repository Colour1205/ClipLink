import { describe, it, expect } from '@ohos/hypium';
import { PacketPipe } from '../main/ets/ble/PacketPipe';
import { BleStream } from '../main/ets/ble/BleStream';
import { ByteQueue } from '../main/ets/ble/ByteQueue';
import { IdentKeys, IdentProgress, identAsCentral, identAsPeripheral } from '../main/ets/ble/IdentExchange';
import { withTimeout } from '../main/ets/ble/Timeout';
import { BleLinkAdapter } from '../main/ets/ble/BleLinkAdapter';
import { tokenInRaw, tokenInServiceData } from '../main/ets/ble/AdvertParse';
import { BUSY_CODE, GattOpQueue } from '../main/ets/ble/GattOpQueue';
import { TcpLineChannel } from '../main/ets/networking/PeerConnection';
import { AdvertVectors, IdentVectors, VECTORS, fromHex, joinHex, toHex } from './BleVectors';

const I: IdentVectors = VECTORS.ident;
const A: AdvertVectors = VECTORS.advert;

// One end of an in-memory GATT link; packets reach the other end a turn later.
class LoopPipe implements PacketPipe {
  other: LoopPipe | null = null;
  sent: Uint8Array[] = [];
  v: number = 20;
  dropped: boolean = false;
  private packetCallback: ((packet: Uint8Array) => void) | null = null;
  private dropCallback: (() => void) | null = null;

  send(packet: Uint8Array): Promise<void> {
    if (this.dropped) return Promise.reject(new Error('dropped'));
    this.sent.push(packet.slice());
    const other: LoopPipe | null = this.other;
    return Promise.resolve().then(() => { other?.deliver(packet.slice()); });
  }

  valueBytes(): number {
    return this.v;
  }

  onPacket(callback: (packet: Uint8Array) => void): void {
    this.packetCallback = callback;
  }

  onDrop(callback: () => void): void {
    this.dropCallback = callback;
  }

  drop(): void {
    if (this.dropped) return;
    this.dropped = true;
    this.dropCallback?.();
    this.other?.drop();
  }

  deliver(packet: Uint8Array): void {
    if (!this.dropped) this.packetCallback?.(packet);
  }

  // The DATA payloads sent, joined, as hex.
  dataHex(): string {
    return joinHex(this.sent.filter((p: Uint8Array) => (p[0] & 0xc0) === 0).map((p: Uint8Array) => p.subarray(1)));
  }
}

class Side {
  pipe: LoopPipe;
  stream: BleStream;
  queue: ByteQueue = new ByteQueue();

  constructor(pipe: LoopPipe) {
    this.pipe = pipe;
    this.stream = new BleStream(pipe);
    this.stream.setSink((bytes: Uint8Array) => this.queue.push(bytes));
    this.stream.onEnd(() => this.queue.end());
  }
}

function linkedSides(v: number = 20): Side[] {
  const a: LoopPipe = new LoopPipe();
  const b: LoopPipe = new LoopPipe();
  a.other = b;
  b.other = a;
  a.v = v;
  b.v = v;
  return [new Side(a), new Side(b)];
}

function keys(own: string, peerId: string, peerKey: string): IdentKeys {
  return { own: fromHex(own), peers: [{ deviceId: peerId, key: fromHex(peerKey) }] };
}

function textOf(line: Uint8Array | null): string {
  if (line === null) return 'null';
  let s = '';
  for (let i = 0; i < line.length; i++) s += String.fromCharCode(line[i]);
  return s;
}

function repeat(c: string, n: number): string {
  let s = '';
  for (let i = 0; i < n; i++) s += c;
  return s;
}

async function identify(central: Side, peripheral: Side, centralKeys: IdentKeys, peripheralKeys: IdentKeys): Promise<string[]> {
  const ids: (string | null)[] = await Promise.all([
    identAsCentral(central.stream, central.queue, centralKeys, () => fromHex(I.nc)),
    identAsPeripheral(peripheral.stream, peripheral.queue, peripheralKeys, () => fromHex(I.np), Promise.resolve(true)),
  ]);
  return ids.map((id: string | null) => id ?? 'null');
}

// What the platform throws while the last GATT operation is still going.
class BusyError extends Error {
  code: number = BUSY_CODE;
}

// The BLE stream, Ident over it and the line channel on top, over an
// in-memory link, against docs/ble-vectors.json where it says what goes on air.
export default function bleLinkTest() {
  describe('BleLink', () => {
    it('identPutsTheVectorBytesOnAir', 0, async () => {
      const sides: Side[] = linkedSides();
      const ids: string[] = await identify(sides[0], sides[1],
        keys(I.k_central, 'peripheral', I.k_peripheral), keys(I.k_peripheral, 'central', I.k_central));
      expect(ids[0]).assertEqual('peripheral');
      expect(ids[1]).assertEqual('central');
      expect(sides[0].pipe.dataHex()).assertEqual(I.central_stream_bytes);
      expect(sides[1].pipe.dataHex()).assertEqual(I.peripheral_stream_bytes);
      sides[0].stream.close();
    });

    it('identWithAStrangersKeyClosesWithReason4', 0, async () => {
      const sides: Side[] = linkedSides();
      const ids: string[] = await identify(sides[0], sides[1],
        keys(I.k_stranger, 'peripheral', I.k_peripheral), keys(I.k_peripheral, 'central', I.k_central));
      expect(ids[0]).assertEqual('null');
      expect(ids[1]).assertEqual('null');
      const sent: Uint8Array[] = sides[1].pipe.sent;
      expect(toHex(sent[sent.length - 1])).assertEqual('8004');
      expect(sides[0].stream.isEnded).assertTrue();
    });

    it('linesCrossTheLinkAfterIdentBothWays', 0, async () => {
      const sides: Side[] = linkedSides(185);
      await identify(sides[0], sides[1],
        keys(I.k_central, 'peripheral', I.k_peripheral), keys(I.k_peripheral, 'central', I.k_central));
      const central: TcpLineChannel = new TcpLineChannel(new BleLinkAdapter(sides[0].stream, sides[0].queue.takeRest()));
      const peripheral: TcpLineChannel = new TcpLineChannel(new BleLinkAdapter(sides[1].stream, sides[1].queue.takeRest()));
      const long: string = repeat('x', 1000);
      await peripheral.writeLine('{"EphemeralPublicKey":"AAAA","Protocol":2}');
      await central.writeLine(long);
      expect(textOf(await central.readLine())).assertEqual('{"EphemeralPublicKey":"AAAA","Protocol":2}');
      expect(textOf(await peripheral.readLine())).assertEqual(long);
      central.close();
      expect(textOf(await peripheral.readLine())).assertEqual('null');
    });

    it('bytesBehindP2ReachTheAdapter', 0, async () => {
      const sides: Side[] = linkedSides();
      await identify(sides[0], sides[1],
        keys(I.k_central, 'peripheral', I.k_peripheral), keys(I.k_peripheral, 'central', I.k_central));
      // The peripheral's handshake line goes before the central has its adapter.
      await sides[1].stream.write(new Uint8Array([0x68, 0x69, 0x0a]));
      await Promise.resolve();
      const central: TcpLineChannel = new TcpLineChannel(new BleLinkAdapter(sides[0].stream, sides[0].queue.takeRest()));
      expect(textOf(await central.readLine())).assertEqual('hi');
      central.close();
    });

    it('aStrangersP1LeavesNoPeerMatched', 0, async () => {
      const sides: Side[] = linkedSides();
      const progress: IdentProgress = new IdentProgress();
      const ids: (string | null)[] = await Promise.all([
        identAsCentral(sides[0].stream, sides[0].queue, keys(I.k_central, 'peripheral', I.k_peripheral),
          () => fromHex(I.nc), progress),
        identAsPeripheral(sides[1].stream, sides[1].queue, keys(I.k_stranger, 'central', I.k_central),
          () => fromHex(I.np), Promise.resolve(true)),
      ]);
      expect(ids[0]).assertNull();
      expect(progress.matched).assertNull();
    });

    it('aGoodP1MarksThePeerEvenIfIdentFailsAfter', 0, async () => {
      const sides: Side[] = linkedSides();
      const progress: IdentProgress = new IdentProgress();
      // The peripheral holds no key for this central: C2 fails.
      const ids: (string | null)[] = await Promise.all([
        identAsCentral(sides[0].stream, sides[0].queue, keys(I.k_central, 'peripheral', I.k_peripheral),
          () => fromHex(I.nc), progress),
        identAsPeripheral(sides[1].stream, sides[1].queue, keys(I.k_peripheral, 'central', I.k_stranger),
          () => fromHex(I.np), Promise.resolve(true)),
      ]);
      expect(ids[1]).assertNull();
      expect(progress.matched).assertEqual('peripheral');
    });

    it('aCentralThatNeverSubscribesIsClosedOut', 0, async () => {
      const sides: Side[] = linkedSides();
      const never: Promise<boolean> = new Promise<boolean>(() => {});
      const started: number = Date.now();
      const ident: Promise<string | null> = identAsPeripheral(sides[1].stream, sides[1].queue,
        keys(I.k_peripheral, 'central', I.k_central), () => fromHex(I.np), never, Date.now, 100);
      await sides[0].stream.write(fromHex(I.c1));
      expect(await ident).assertNull();
      expect(Date.now() - started < 1000).assertTrue();
      const sent: Uint8Array[] = sides[1].pipe.sent;
      expect(toHex(sent[sent.length - 1])).assertEqual('8004');
      expect(sides[1].pipe.dropped).assertTrue();
    });

    it('timeoutGivesTheFallbackOrTheValue', 0, async () => {
      expect(await withTimeout(new Promise<boolean>(() => {}), 10, false)).assertFalse();
      expect(await withTimeout(Promise.resolve(true), 1000, false)).assertTrue();
    });

    it('unreadBytesTheReaderHoldsCloseWithReason3', 0, async () => {
      const sides: Side[] = linkedSides();
      sides[1].stream.setUnread(() => 4 * 1024 * 1024);
      await sides[0].stream.write(new Uint8Array([0x41]));
      await Promise.resolve();
      const sent: Uint8Array[] = sides[1].pipe.sent;
      expect(toHex(sent[sent.length - 1])).assertEqual('8003');
    });

    it('readsTheTokenFromTheScanResponse', 0, () => {
      expect(toHex(tokenInRaw(fromHex(A.scan_response)) ?? new Uint8Array(0))).assertEqual(A.token);
      expect(tokenInRaw(fromHex(A.primary))).assertNull();
      expect(tokenInRaw(fromHex('ff'))).assertNull();
      const map: Map<string, Uint8Array> = new Map<string, Uint8Array>();
      map.set(VECTORS.uuids.service.toUpperCase(), fromHex(A.service_data_value));
      expect(toHex(tokenInServiceData(map) ?? new Uint8Array(0))).assertEqual(A.token);
      map.set(VECTORS.uuids.service.toUpperCase(), fromHex('a1b2c3'));
      expect(tokenInServiceData(map)).assertNull();
    });

    it('gattOpsRetryWhileBusyOnly', 0, async () => {
      const queue: GattOpQueue = new GattOpQueue(1);
      let calls: number = 0;
      await queue.run(async () => {
        calls++;
        if (calls < 3) throw new BusyError('busy');
      });
      expect(calls).assertEqual(3);
      let failed: boolean = false;
      await queue.run(async () => { throw new Error('gone'); }).catch(() => { failed = true; });
      expect(failed).assertTrue();
    });
  });
}
