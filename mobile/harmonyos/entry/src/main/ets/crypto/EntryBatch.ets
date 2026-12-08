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
export const MAX_BATCH_COUNT: number = 50;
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

// One tag per item sent together, or none at all for a single item (or more
// than a batch may hold, which then goes out as separate items, as before).
export function batchTags(count: number, id: string): (EntryBatch | null)[] {
  const tags: (EntryBatch | null)[] = [];
  const tagged: boolean = count >= MIN_BATCH_COUNT && count <= MAX_BATCH_COUNT;
  for (let i = 0; i < count; i++) tags.push(tagged ? { Id: id, Index: i, Count: count } : null);
  return tags;
}

const base64Helper = new util.Base64Helper();

export function newBatchId(): string {
  const bytes: Uint8Array = cryptoFramework.createRandom().generateRandomSync(BATCH_ID_BYTES).data;
  return base64Helper.encodeToStringSync(bytes);
}
