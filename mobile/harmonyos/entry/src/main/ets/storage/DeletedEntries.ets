// Deleting a synced item (or clearing them all) leaves a tombstone here, so
// a peer's next history_batch - or a relay of the same live entry - can't
// bring it back. A peer that speaks sync v2 is told with a delete message, and
// hears of the newest tombstones in every history_head (see recent); one that
// does not keeps its copies. Same records as the Windows daemon's deleted{label}.json - {Key,
// DeletedAt} - capped at 2000, oldest dropped first. Kept as one JSON string
// under one preferences key, same tradeoff as HistoryAccess.ets.

import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { ClipboardEntry } from '../crypto/Signing';

const PREFERENCES_NAME = 'cliplink_deleted';
const DELETED_KEY = 'entries';
const MAX_DELETED = 2000;

const textEncoder = util.TextEncoder.create('utf-8');

// See DeletedEntries.forHead.
export interface DeletedForHead {
  keys: string[];
  mark: number;
}

export interface DeletedEntry {
  Key: string;
  DeletedAt: number; // ms since the epoch
}

// Lowercase hex SHA-256 of the text's UTF-8 bytes. Also what DeviceName.ets's
// deviceFingerprint fingerprints a device id with.
export function sha256Hex(text: string): string {
  const md = cryptoFramework.createMd('SHA256');
  md.updateSync({ data: textEncoder.encodeInto(text) });
  const digest = md.digestSync().data;
  let out = '';
  for (let i = 0; i < digest.length; i++) {
    out += digest[i].toString(16).padStart(2, '0');
  }
  return out;
}

// What names one entry on every platform: its Signature exactly as stored.
// Every synced entry is signed - the fallback only covers one that isn't.
export function entryKey(entry: ClipboardEntry): string {
  if (entry.Signature) return entry.Signature;
  return `${entry.DeviceId}|${entry.Type}|${entry.Timestamp}|${sha256Hex(entry.Content)}`;
}

// What DeletedEntries.forHead gives, from its records (oldest first) and
// how many it has appended this run. Pure, for the tests.
export function tombstonesForHead(records: DeletedEntry[], appended: number, since: number | null,
  limit: number): DeletedForHead {
  const fresh: number = since === null ? limit : Math.max(0, appended - since);
  const count: number = Math.min(fresh, limit, records.length);
  const keys: string[] = records.slice(records.length - count).reverse().map((r: DeletedEntry) => r.Key);
  return { keys: keys, mark: appended };
}

export class DeletedEntries {
  private prefs: preferences.Preferences | null = null;
  // Read once, then kept in step with every write: it's checked for every
  // entry of every history_batch, too often to re-parse 2000 records each time.
  private records: DeletedEntry[] | null = null;
  private keys: Set<string> = new Set();
  // How many keys add has recorded this run (see forHead): one already
  // recorded does not count again, and dropping the oldest leaves it be.
  private appended: number = 0;

  private async load(context: common.UIAbilityContext): Promise<DeletedEntry[]> {
    if (this.records !== null) return this.records;
    const prefs = await preferences.getPreferences(context, PREFERENCES_NAME);
    // Another caller may have finished loading while this one waited.
    if (this.records !== null) return this.records;
    let records: DeletedEntry[];
    try {
      const parsed = JSON.parse(prefs.getSync(DELETED_KEY, '[]') as string) as DeletedEntry[];
      // Anything but an array would throw below, on every incoming entry.
      records = Array.isArray(parsed) ? parsed : [];
    } catch (e) {
      // corrupt preferences value - start over rather than crash, same
      // policy as HistoryAccess.ets
      records = [];
    }
    // Oldest first, so add() trims the excess from the front.
    records.sort((a: DeletedEntry, b: DeletedEntry) => a.DeletedAt - b.DeletedAt);
    this.prefs = prefs;
    this.records = records;
    this.keys = new Set(records.map((r: DeletedEntry) => r.Key));
    return records;
  }

  async contains(context: common.UIAbilityContext, key: string): Promise<boolean> {
    await this.load(context);
    return this.keys.has(key);
  }

  // The keys of the `limit` most recent tombstones, the most recently deleted
  // first (what a v2 history_head lists).
  async recent(context: common.UIAbilityContext, limit: number): Promise<string[]> {
    const records = await this.load(context);
    return records.slice(Math.max(0, records.length - limit)).reverse().map((r: DeletedEntry) => r.Key);
  }

  // What a head lists, with the count it was read at (the mark a later delta
  // starts from, see HeadMarks): the keys recorded since mark `since` (null:
  // the most recent), the most recently deleted first, at most `limit`. Read
  // together, with nothing awaited in between.
  async forHead(context: common.UIAbilityContext, since: number | null, limit: number): Promise<DeletedForHead> {
    const records = await this.load(context);
    return tombstonesForHead(records, this.appended, since, limit);
  }

  // Records these keys as deleted now. One already recorded keeps its
  // original time, as on Windows. Nothing awaits between reading the
  // records and putSync, so two adds running at once can't lose each
  // other's keys.
  async add(context: common.UIAbilityContext, keys: string[]): Promise<void> {
    const records = await this.load(context);
    const now = Date.now();
    let changed = false;
    for (const key of keys) {
      if (this.keys.has(key)) continue;
      this.keys.add(key);
      records.push({ Key: key, DeletedAt: now });
      this.appended++;
      changed = true;
    }
    if (!changed) return;
    if (records.length > MAX_DELETED) {
      const dropped = records.splice(0, records.length - MAX_DELETED);
      for (const record of dropped) {
        this.keys.delete(record.Key);
      }
    }
    const prefs = this.prefs as preferences.Preferences;
    prefs.putSync(DELETED_KEY, JSON.stringify(records));
    await prefs.flush();
  }
}
