import { describe, it, expect } from '@ohos/hypium';
import { batchTags, validEntryBatch, EntryBatch } from '../main/ets/crypto/EntryBatch';
import { ClipboardEntry, signedText, storedEntry } from '../main/ets/crypto/Signing';

// A peer's Batch as it arrives: parsed JSON, any shape.
function parsed(json: string): Object {
  return JSON.parse(json) as Object;
}

function entry(batchJson: string | null): ClipboardEntry {
  const e: ClipboardEntry = { Content: 'c', Type: 'file', DeviceId: 'd', Timestamp: 't', Signature: 's' };
  if (batchJson !== null) e.Batch = parsed(batchJson) as EntryBatch;
  return e;
}

export default function entryBatchTest() {
  describe('EntryBatch', () => {
    it('tagsOnlyWhenSeveral', 0, () => {
      expect(batchTags(1, 'id')[0]).assertNull();
      expect(batchTags(0, 'id').length).assertEqual(0);
      const two = batchTags(2, 'id');
      expect((two[0] as EntryBatch).Index).assertEqual(0);
      expect((two[1] as EntryBatch).Index).assertEqual(1);
      expect((two[1] as EntryBatch).Count).assertEqual(2);
      expect((two[1] as EntryBatch).Id).assertEqual('id');
    });
    it('aGroupOverTheCapTagsItsLastHundred', 0, () => {
      const tags = batchTags(101, 'id');
      expect(tags[0]).assertNull();
      expect((tags[1] as EntryBatch).Index).assertEqual(0);
      expect((tags[100] as EntryBatch).Index).assertEqual(99);
      expect((tags[100] as EntryBatch).Count).assertEqual(100);
      expect((batchTags(100, 'id')[0] as EntryBatch).Count).assertEqual(100);
    });
    it('tagsOnlyTheLastKept', 0, () => {
      const tags = batchTags(30, 'id', 25);
      expect(tags.length).assertEqual(30);
      expect(tags[4]).assertNull();
      expect((tags[5] as EntryBatch).Index).assertEqual(0);
      expect((tags[29] as EntryBatch).Index).assertEqual(24);
      expect((tags[29] as EntryBatch).Count).assertEqual(25);
      expect(batchTags(3, 'id', 1)[2]).assertNull();
    });
    it('acceptsWellFormed', 0, () => {
      expect((validEntryBatch(parsed('{"Id":"a","Index":99,"Count":100}')) as EntryBatch).Count).assertEqual(100);
      const b = validEntryBatch(parsed('{"Id":"abc","Index":1,"Count":3}')) as EntryBatch;
      expect(b.Id).assertEqual('abc');
      expect(b.Index).assertEqual(1);
      expect(b.Count).assertEqual(3);
    });
    it('rejectsMalformed', 0, () => {
      const bad: string[] = [
        '{"Id":"a","Index":0,"Count":1}', '{"Id":"a","Index":0,"Count":101}', '{"Id":"a","Index":-1,"Count":2}',
        '{"Id":"a","Index":2,"Count":2}', '{"Id":"","Index":0,"Count":2}', `{"Id":"${'x'.repeat(65)}","Index":0,"Count":2}`,
        '{"Id":"a","Index":"0","Count":2}', '{"Id":"a","Index":0.5,"Count":2}', '{"Id":7,"Index":0,"Count":2}', '"text"', '[1,2]',
      ];
      for (const b of bad) expect(validEntryBatch(parsed(b))).assertNull();
      expect(validEntryBatch(undefined)).assertNull();
      expect(validEntryBatch(null)).assertNull();
    });
    it('storedKeepsValidBatchOnly', 0, () => {
      const kept = storedEntry(entry('{"Id":"abc","Index":0,"Count":2}'), 't');
      expect((kept.Batch as EntryBatch).Id).assertEqual('abc');
      expect(storedEntry(entry('{"Id":"abc","Index":5,"Count":2}'), 't').Batch).assertUndefined();
      expect(storedEntry(entry(null), 't').Batch).assertUndefined();
    });
    it('notSigned', 0, () => {
      expect(signedText(entry('{"Id":"abc","Index":0,"Count":2}'))).assertEqual(signedText(entry(null)));
    });
  });
}
