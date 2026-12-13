// From a radio connection to an identified stream, for both roles: the
// segment layer goes on the connection, Ident runs, and what is left is ready
// for the ClipLink handshake (docs/ble-wire.md §5, §7).

import { BleGattClient } from './BleGattClient';
import { BleLinkAdapter } from './BleLinkAdapter';
import { BleStream } from './BleStream';
import { ByteQueue } from './ByteQueue';
import { IdentKeys, RandomBytes, identAsCentral, identAsPeripheral } from './IdentExchange';
import { PacketPipe } from './PacketPipe';
import { ServerPipe } from './BleGattServer';

export type SetupFailure = 'connect' | 'ident';

export class IdentifiedLink {
  readonly deviceId: string;
  readonly adapter: BleLinkAdapter;

  constructor(deviceId: string, adapter: BleLinkAdapter) {
    this.deviceId = deviceId;
    this.adapter = adapter;
  }
}

export class SetupResult {
  link: IdentifiedLink | null = null;
  failure: SetupFailure | null = null;
  // The stream, while it is up, so a stop can end it mid-setup.
  stream: BleStream | null = null;
}

function streamOver(pipe: PacketPipe, queue: ByteQueue): BleStream {
  const stream: BleStream = new BleStream(pipe);
  stream.setSink((bytes: Uint8Array) => queue.push(bytes));
  stream.onEnd(() => queue.end());
  return stream;
}

async function identified(stream: BleStream, queue: ByteQueue, ident: Promise<string | null>,
  result: SetupResult): Promise<SetupResult> {
  let deviceId: string | null = null;
  try {
    deviceId = await ident;
  } catch (e) {
    stream.close();
  }
  if (deviceId === null || stream.isEnded) {
    result.failure = 'ident';
    return result;
  }
  result.link = new IdentifiedLink(deviceId, new BleLinkAdapter(stream, queue.takeRest()));
  return result;
}

// Central: connects to the advertiser at `address` and runs Ident.
export async function dialAndIdent(address: string, keys: IdentKeys, random: RandomBytes,
  result: SetupResult = new SetupResult()): Promise<SetupResult> {
  const client: BleGattClient = new BleGattClient(address);
  try {
    await client.open();
  } catch (e) {
    result.failure = 'connect';
    return result;
  }
  const queue: ByteQueue = new ByteQueue();
  const stream: BleStream = streamOver(client, queue);
  result.stream = stream;
  return identified(stream, queue, identAsCentral(stream, queue, keys, random), result);
}

// Peripheral: runs Ident with a central that touched the service.
export function acceptAndIdent(pipe: ServerPipe, keys: IdentKeys, random: RandomBytes,
  result: SetupResult = new SetupResult()): Promise<SetupResult> {
  const queue: ByteQueue = new ByteQueue();
  const stream: BleStream = streamOver(pipe, queue);
  result.stream = stream;
  return identified(stream, queue, identAsPeripheral(stream, queue, keys, random, pipe.subscribed), result);
}
