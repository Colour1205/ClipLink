// Step 5 of the build order in ../../../../README.md: networking.
// Mirrors windows/ClipLink/Engine/Networking/Discovery.cs exactly — same port, same
// beacon format ("{tcpPort}:{deviceID}:{proof}:{address}:-:{name}", "-" for
// absent fields), same 2-second send interval. Device IDs are base64
// (from DeviceIdentity.ets / DeviceIdentity.cs), which never contains ":", so
// splitting on ":" is safe - and so is the name, sent as Base64 of its UTF-8
// for exactly that reason. The fifth field is always "-" (see encodeBeacon).
// Older builds stop reading after it, and a beacon from one simply has no name.
//
// Whether LAN broadcast actually works without any extra permission beyond
// INTERNET was flagged as a genuine unknown in the step-2 spike, deferred
// here since it needs real socket code to test - this is that test.

import socket from '@ohos.net.socket';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { normalizeDeviceName } from '../identity/DeviceName';
import { BeaconReplies } from './BeaconReplies';
import { BeaconGates, OPEN_GATES } from './BeaconGates';

const PORT = 49000;
const BROADCAST_ADDRESS = '255.255.255.255';
const SEND_INTERVAL_MS = 2000;
// The two extra beacons after the first, from the moment discovery is up.
const FOLLOW_UP_MS: number[] = [300, 900];
// Standard Base64 with padding - what every platform's name field uses.
const BASE64_PATTERN = new RegExp('^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$');

const base64Helper = new util.Base64Helper();
const nameEncoder = util.TextEncoder.create('utf-8');
// Deliberately NOT fatal: this one decoder is shared by every beacon, and a
// fatal decoder that throws mid-conversion may not reset its state - one bad
// name from any device could then garble or drop every name after it. A
// lenient decoder turns bad bytes into U+FFFD instead, which the round trip
// in decodeBeaconName catches.
const nameDecoder = util.TextDecoder.create('utf-8');

// "-" when there's no name to send.
function encodeBeaconName(name: string | null): string {
  const normalized: string | null = name !== null ? normalizeDeviceName(name) : null;
  if (normalized === null) return '-';
  return base64Helper.encodeToStringSync(nameEncoder.encodeInto(normalized));
}

function sameBytes(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) {
    if (a[i] !== b[i]) return false;
  }
  return true;
}

// Null for "-", empty, bad Base64 or bad UTF-8 - an unreadable name never
// costs the rest of the beacon. Stray whitespace around the field is
// tolerated, as the Windows, Android and iOS decoders do.
function decodeBeaconName(rawField: string | undefined): string | null {
  if (rawField === undefined) return null;
  const field: string = rawField.trim();
  if (field.length === 0 || field === '-') return null;
  if (!BASE64_PATTERN.test(field)) return null;
  try {
    const bytes: Uint8Array = base64Helper.decodeSync(field);
    const text: string = nameDecoder.decodeToString(bytes);
    // Valid UTF-8 re-encodes to exactly the bytes it came from; anything
    // the decoder had to replace with U+FFFD doesn't.
    if (!sameBytes(nameEncoder.encodeInto(text), bytes)) return null;
    return normalizeDeviceName(text);
  } catch (e) {
    return null;
  }
}

export interface PeerBeacon {
  tcpPort: number;
  deviceId: string;
  proof: string | null;
  address: string | null;
  // The sender's display name, or null when it sent none (an older build)
  // or it didn't decode. See decodeBeaconName.
  name: string | null;
  senderIp: string;
}

// Whether two beacons say the same thing, field for field.
export function sameBeacon(a: PeerBeacon, b: PeerBeacon): boolean {
  return a.tcpPort === b.tcpPort && a.deviceId === b.deviceId && a.proof === b.proof && a.address === b.address
    && a.name === b.name && a.senderIp === b.senderIp;
}

// The beacon as sent. "-" stands in for a missing proof, address or name, so
// the name is always the sixth field. The fifth is always "-" too: it used to
// say the sender's Pairing screen was open, and stays only so builds from
// before and after that read each other. Nothing reads it any more.
export function encodeBeacon(tcpPort: number, deviceId: string, proof: string | null, address: string | null, name: string | null): string {
  return `${tcpPort}:${deviceId}:${proof ?? '-'}:${address ?? '-'}:-:${encodeBeaconName(name)}`;
}

// Null for a datagram too short to be a beacon. The fifth field is skipped
// whatever it holds (an older build sends "1" there), and a beacon from a
// build that sends no name just has none.
export function parseBeacon(text: string, senderIp: string): PeerBeacon | null {
  const parts = text.split(':');
  if (parts.length < 3) return null; // malformed/old-format beacon, ignore
  const beacon: PeerBeacon = {
    tcpPort: Number(parts[0]),
    deviceId: parts[1],
    proof: parts[2] === '-' ? null : parts[2],
    address: parts.length > 3 && parts[3] !== '-' ? parts[3] : null,
    name: parts.length > 5 ? decodeBeaconName(parts[5]) : null,
    senderIp: senderIp,
  };
  return beacon;
}

export class Discovery {
  private udp: socket.UDPSocket | null = null;
  private sendTimerId: number = -1;
  private peerCallback: ((beacon: PeerBeacon) => void) | null = null;
  private errorCallback: ((context: string, error: BusinessError) => void) | null = null;
  private decoder = util.TextDecoder.create('utf-8');
  // start() and stop() run one at a time, in the order they were asked for.
  // A cold start asks for a start and, within moments, onPageShow asks for a
  // restart: run side by side they bind the fixed port twice, and the loser
  // fails with EADDRINUSE and has to wait to try again.
  private turn: Promise<void> = Promise.resolve();
  // Sends one beacon now, for as long as the socket it belongs to is up.
  private sendNow: (() => void) | null = null;
  // Each sender heard gets this device's beacon back by unicast (see BeaconReplies).
  private replies: BeaconReplies = new BeaconReplies();

  onPeerDiscovered(callback: (beacon: PeerBeacon) => void): void {
    this.peerCallback = callback;
  }

  // Surfaced explicitly rather than swallowed - a bind/send failure here
  // (e.g. broadcast blocked) is itself a finding worth seeing, same lesson
  // as every other spike in this project so far.
  onError(callback: (context: string, error: BusinessError) => void): void {
    this.errorCallback = callback;
  }

  // getProof, getOwnAddress and getOwnName are all called fresh on every
  // beacon, not just once at start - each can change live (a passphrase set
  // later, a manually-entered Tailscale IP, or the device renamed on the Me
  // screen) and must take effect without a restart, same reasoning as
  // Discovery.cs's own getProof callback. gates says who may hear each
  // beacon (see BeaconGates); the socket listens whatever it says.
  start(deviceId: string, tcpPort: number, getProof: () => string | null, getOwnAddress: () => string | null, getOwnName: () => string | null,
    gates: BeaconGates = OPEN_GATES): Promise<void> {
    const run: Promise<void> = this.turn.then(() => this.begin(deviceId, tcpPort, getProof, getOwnAddress, getOwnName, gates));
    // The caller gets the failure; the next turn starts either way.
    this.turn = run.catch((): void => { /* reported to the caller */ });
    return run;
  }

  // Awaits the socket close instead of firing it off. A caller that stops
  // and immediately restarts discovery (see Index.ets's onPageShow) would
  // otherwise race the old socket's release and get EADDRINUSE from the
  // new bind on the same fixed port - which killed discovery for the rest
  // of the session, because the failed start was never retried.
  stop(): Promise<void> {
    const run: Promise<void> = this.turn.then(() => this.end());
    this.turn = run.catch((): void => { /* nothing to report */ });
    return run;
  }

  // One beacon right now, if discovery is up: a device that just came into
  // view (see Index.ets's onPageShow) says so at once instead of at the next tick.
  beaconNow(): void {
    this.sendNow?.();
  }

  private async begin(deviceId: string, tcpPort: number, getProof: () => string | null, getOwnAddress: () => string | null, getOwnName: () => string | null,
    gates: BeaconGates): Promise<void> {
    if (this.udp !== null) {
      // Already up (a second start asked for just after the first): say so
      // again at once, rather than binding the port a second time.
      this.beaconNow();
      return;
    }
    const udp = socket.constructUDPSocketInstance();
    this.udp = udp;

    const beaconText = (): string => encodeBeacon(tcpPort, deviceId, getProof(), getOwnAddress(), getOwnName());

    udp.on('message', (info: socket.SocketMessageInfo) => {
      const text = this.decoder.decodeToString(new Uint8Array(info.message));
      const beacon: PeerBeacon | null = parseBeacon(text, info.remoteInfo.address);
      if (beacon === null) return;
      this.peerCallback?.(beacon);
      if (beacon.deviceId === deviceId || this.udp !== udp) return;
      if (!gates.shouldAnswer(beacon.deviceId)) return;
      if (!this.replies.shouldReply(beacon.senderIp, Date.now())) return;
      udp.send({ data: beaconText(), address: { address: beacon.senderIp, port: PORT } })
        .catch((e: BusinessError) => {
          this.errorCallback?.('reply', e);
        });
    });

    try {
      await udp.bind({ address: '0.0.0.0', port: PORT });
      await udp.setExtraOptions({ broadcast: true });
    } catch (e) {
      this.errorCallback?.('bind/setExtraOptions', e as BusinessError);
      // Not left looking "up": the next start must bind again.
      this.udp = null;
      try {
        await udp.close();
      } catch (closeError) {
        // never opened - fine
      }
      throw e as Error;
    }

    const sendTo = (address: string): void => {
      udp.send({ data: beaconText(), address: { address: address, port: PORT } })
        .catch((e: BusinessError) => {
          this.errorCallback?.('send', e);
        });
    };
    const send = (): void => {
      // A beacon after a stop (a late follow-up below) is not sent.
      if (this.udp !== udp) return;
      if (gates.isAnnouncing()) {
        sendTo(BROADCAST_ADDRESS);
        return;
      }
      // Hidden: only trusted devices hear it, each at its own address.
      for (const address of gates.hiddenTargets()) sendTo(address);
    };
    this.sendNow = send;
    // At once - the other devices dial a device they hear, so waiting for
    // the first tick would put 2 s on every start - and twice more soon
    // after: Wi-Fi coming out of power save can drop the very first broadcast.
    send();
    setTimeout(send, FOLLOW_UP_MS[0]);
    setTimeout(send, FOLLOW_UP_MS[1]);
    this.sendTimerId = setInterval(send, SEND_INTERVAL_MS);
  }

  private async end(): Promise<void> {
    if (this.sendTimerId !== -1) {
      clearInterval(this.sendTimerId);
      this.sendTimerId = -1;
    }
    this.sendNow = null;
    this.replies.clear();
    const udp = this.udp;
    this.udp = null;
    if (udp !== null) {
      try {
        await udp.close();
      } catch (e) {
        // already closed or never opened - fine
      }
    }
  }
}
