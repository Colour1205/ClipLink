// What older peers cannot take, the plain parts: the two handshake
// capabilities that tell a new build from an older one, and the rules that
// follow from them. No sockets, files or preferences in here, so
// entry/src/test can run all of it; HistorySync and SyncManager put it to
// work. Mirrors the "Caps" part of docs/protocol.md.
//
// "history-100": the peer keeps 100 items. A peer that speaks sync v2 and
// does not list it (every 2.2.x and 2.3.x build) keeps 25. A head to it lists
// at most the newest 25 keys, and leaves out everything at or before the
// "floor" it set by deleting here (see HistoryFloors): otherwise its Clear
// all would be undone by the older items this device still holds.
//
// "big-files": the peer accepts files over 1 GiB. Older builds refused them,
// and a new sender that streams one anyway has it thrown away and asked for
// again, over and over. Such a file is never offered to a peer without it:
// no live entry, no place in a head or batch, no stream.

import { ClipboardEntry, canonicalTimestamp } from '../crypto/Signing';
import { FilePayload } from '../storage/FilePayload';
import { PROTOCOL_VERSION, unixMillis } from './SyncProtocol';

export const HISTORY_100_CAP: string = 'history-100';
export const BIG_FILES_CAP: string = 'big-files';
// "ble-standby" (docs/ble-wire.md §10): the peer parks a BLE link beside IP,
// takes dual-sent lines, sends and obeys ip_lost, and pings every 3 s.
export const BLE_STANDBY_CAP: string = 'ble-standby';
// A file over this size (strictly) is big: older receivers accept exactly 1 GiB.
export const BIG_FILE_BYTES: number = 1073741824;
// A legacy-25 peer's head lists at most this many keys.
export const LEGACY_HEAD_KEYS: number = 25;

// What the other end of a connection can take, from its handshake. id: the
// peer's device id, which its floor is kept under.
export interface PeerTraits {
  id: string;
  legacy25: boolean;
  bigFiles: boolean;
}

// A peer that takes everything this build sends (a new build).
export const NEW_PEER: PeerTraits = { id: '', legacy25: false, bigFiles: true };

// The traits of a peer whose handshake said `protocol` and listed `caps`.
export function traitsOf(id: string, protocol: number, caps: string[]): PeerTraits {
  return {
    id: id,
    legacy25: protocol >= PROTOCOL_VERSION && !caps.includes(HISTORY_100_CAP),
    bigFiles: caps.includes(BIG_FILES_CAP),
  };
}

export function isBigFile(size: number): boolean {
  return typeof size === 'number' && size > BIG_FILE_BYTES;
}

// Whether the entry is a file whose descriptor says it is big.
export function isBigFileEntry(entry: ClipboardEntry): boolean {
  if (entry.Type !== 'file') return false;
  try {
    const payload: FilePayload = JSON.parse(entry.Content) as FilePayload;
    return payload !== null && typeof payload === 'object' && isBigFile(payload.FileSize);
  } catch (e) {
    return false;
  }
}

// Whether the entry may be offered to this peer at all.
export function offerable(entry: ClipboardEntry, peer: PeerTraits): boolean {
  return peer.bigFiles || !isBigFileEntry(entry);
}

// The entries of `history` a head or batch to this peer may name: none it
// cannot take, and for a legacy-25 peer none at or before `floor` (Unix ms;
// 0 = no floor).
export function entriesFor(history: ClipboardEntry[], peer: PeerTraits, floor: number): ClipboardEntry[] {
  return history.filter((entry: ClipboardEntry) => {
    if (!offerable(entry, peer)) return false;
    if (!peer.legacy25 || floor <= 0) return true;
    return unixMillis(canonicalTimestamp(entry.Timestamp)) > floor;
  });
}

// The newest time (Unix ms) among the entries of `history` that `keys` name,
// or 0 when none of them is here: what a legacy-25 peer's delete raises its
// floor to.
export function newestTimeOf(history: ClipboardEntry[], keys: string[], keyOf: (entry: ClipboardEntry) => string): number {
  const named: Set<string> = new Set<string>(keys);
  let newest: number = 0;
  for (const entry of history) {
    if (!named.has(keyOf(entry))) continue;
    newest = Math.max(newest, unixMillis(canonicalTimestamp(entry.Timestamp)));
  }
  return newest;
}

// Whether a link to this peer may stand by beside IP (docs/ble-wire.md §10.1).
export function takesStandby(caps: string[]): boolean {
  return caps.includes(BLE_STANDBY_CAP);
}
