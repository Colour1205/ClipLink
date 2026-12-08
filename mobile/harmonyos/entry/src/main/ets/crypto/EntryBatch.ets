// The optional, unsigned Batch an entry carries when one user action sent it
// together with others (several files picked or shared at once): the same Id
// on each, its place, and how many there are. A receiver can then put them on
// its clipboard together instead of one replacing the other (Windows writes
// them as one file list). Like Name it is outside the signature and arrives
// inside an authenticated session; builds that do not know it ignore it.

import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';

export interface EntryBatch {
  Id: string;
  Index: number;
  Count: number;
}

export const MIN_BATCH_COUNT: number = 2;
export const MAX_BATCH_COUNT: number = 100;
export const MAX_BATCH_ID_LENGTH: number = 64;
const BATCH_ID_BYTES: number = 16;

// The batch as this device keeps it, or null for none or for anything out of
// bounds (a peer's text is never trusted to be well formed).
export function validEntryBatch(raw: Object | undefined | null): EntryBatch | null {
  if (raw === undefined || raw === null || typeof raw !== 'object') return null;
  const fields = raw as Record<string, Object>;
  const id: Object = fields['Id'];
  const index: Object = fields['Index'];
  const count: Object = fields['Count'];
  if (typeof id !== 'string' || id.length === 0 || id.length > MAX_BATCH_ID_LENGTH) return null;
  if (typeof index !== 'number' || typeof count !== 'number') return null;
  if (!Number.isInteger(index) || !Number.isInteger(count)) return null;
  if (count < MIN_BATCH_COUNT || count > MAX_BATCH_COUNT || index < 0 || index >= count) return null;
  return { Id: id, Index: index, Count: count };
}

// One tag per item of an action that sends count entries, in the order they
// go out. Only the last `kept` are tagged, all with the same Id: a receiver
// keeps only its newest history items (MAX_HISTORY_ITEMS), and a member it has
// trimmed can't go on its clipboard, so a Count above that could never be met.
// Never more than MAX_BATCH_COUNT are tagged: a larger group tags its last
// MAX_BATCH_COUNT. Nulls for the rest, and for all of them when fewer than
// MIN_BATCH_COUNT would be tagged. Same rule as Windows' BatchTag.For.
export function batchTags(count: number, id: string, kept: number = MAX_BATCH_COUNT): (EntryBatch | null)[] {
  const tags: (EntryBatch | null)[] = [];
  for (let i = 0; i < count; i++) tags.push(null);
  const tagged: number = Math.min(count, kept, MAX_BATCH_COUNT);
  if (tagged < MIN_BATCH_COUNT) return tags;
  for (let index = 0; index < tagged; index++) tags[count - tagged + index] = { Id: id, Index: index, Count: tagged };
  return tags;
}

const base64Helper = new util.Base64Helper();

export function newBatchId(): string {
  const bytes: Uint8Array = cryptoFramework.createRandom().generateRandomSync(BATCH_ID_BYTES).data;
  return base64Helper.encodeToStringSync(bytes);
}
