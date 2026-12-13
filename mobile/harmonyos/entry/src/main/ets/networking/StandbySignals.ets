// Hot standby, the plain parts (docs/ble-wire.md §10): the timers both sides
// agree on, when an IP link counts as dead next to a live standby, which
// lines also go on the standby, and the session tag that ip_lost names. No
// sockets in here, so entry/src/test can run all of it; SyncManager puts it to
// work. Windows has the same in Engine/Networking/StandbySignals.cs.

import { asciiBytes, concatBytes, utf8Bytes } from '../ble/BleBytes';
import { sha256 } from '../ble/Sha256';

export const HEARTBEAT_MS: number = 3000;
export const IP_SILENCE_MS: number = 6500;
export const STANDBY_TICK_MS: number = 1000;
export const DUAL_SEND_MAX_LINE: number = 4096;
export const IP_LOST_TYPE: string = 'ip_lost';
export const TAG_LABEL: string = 'CLB1-tag';
const TAG_BYTES: number = 8;
const TAG_PATTERN: RegExp = /^[0-9a-f]{16}$/;
// A sealed line before its Base64: nonce (12) and GCM tag (16) around the text.
const SEAL_OVERHEAD: number = 28;

interface IpLostPayload {
  Session: string;
}

interface IpLostEnvelope {
  Type: string;
  Payload: string;
}

// The IP link has been silent long enough while the standby still hears the peer.
export function ipLooksDead(ipSilentMs: number, standbySilentMs: number): boolean {
  return ipSilentMs >= IP_SILENCE_MS && standbySilentMs < IP_SILENCE_MS;
}

// The Base64 line, without its '\n', that a message of this many UTF-8 bytes seals to.
export function sealedLineBytes(plainBytes: number): number {
  return Math.ceil((plainBytes + SEAL_OVERHEAD) / 3) * 4;
}

// Whether a live line of this type also goes on the standby: every delete, and
// an entry whose sealed line is at most DUAL_SEND_MAX_LINE bytes.
export function dualSendable(type: string, json: string): boolean {
  if (type === 'delete') return true;
  if (type !== 'entry') return false;
  // UTF-8 never takes fewer bytes than UTF-16 units, so a long string is out
  // before it is encoded.
  if (sealedLineBytes(json.length) > DUAL_SEND_MAX_LINE) return false;
  return sealedLineBytes(utf8Bytes(json).length) <= DUAL_SEND_MAX_LINE;
}

function hex(bytes: Uint8Array): string {
  let out: string = '';
  for (let i = 0; i < bytes.length; i++) out += (bytes[i] < 16 ? '0' : '') + bytes[i].toString(16);
  return out;
}

// lowercase hex(SHA-256("CLB1-tag" || sessionKey)[0..8]). The key never leaves here.
export function sessionTag(sessionKey: Uint8Array): string {
  return hex(sha256(concatBytes([asciiBytes(TAG_LABEL), sessionKey])).slice(0, TAG_BYTES));
}

export function ipLostPayload(tag: string): string {
  const payload: IpLostPayload = { Session: tag };
  return JSON.stringify(payload);
}

export function ipLostLine(tag: string): string {
  const envelope: IpLostEnvelope = { Type: IP_LOST_TYPE, Payload: ipLostPayload(tag) };
  return JSON.stringify(envelope);
}

// The tag an ip_lost payload names, or null for anything malformed.
export function parseIpLostTag(payload: string): string | null {
  try {
    const parsed: IpLostPayload = JSON.parse(payload) as IpLostPayload;
    if (parsed === null || typeof parsed !== 'object') return null;
    const tag: Object | null | undefined = parsed.Session as Object | null | undefined;
    return typeof tag === 'string' && TAG_PATTERN.test(tag) ? tag : null;
  } catch (e) {
    return null;
  }
}
