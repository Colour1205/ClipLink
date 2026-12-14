import { describe, it, expect } from '@ohos/hypium';
import { ClipboardEntry } from '../main/ets/crypto/Signing';
import {
  ANSWER_TEXT_BYTES, BLE_HEAD_DELETED, BLE_HEAD_KEYS, BLE_LINK_POLICY, IP_LINK_POLICY
} from '../main/ets/networking/LinkPolicy';
import { MAX_HEAD_DELETED, MAX_HEAD_KEYS_V2 } from '../main/ets/networking/SyncProtocol';
import { LinkOutbox } from '../main/ets/networking/LinkOutbox';

function settle(): Promise<void> {
  return new Promise<void>((resolve: () => void) => { setTimeout(resolve, 0); });
}

function entry(type: string, content: string, minute: number): ClipboardEntry {
  const mm: string = minute < 10 ? `0${minute}` : `${minute}`;
  return { Content: content, Type: type, DeviceId: 'd', Timestamp: `2026-01-01T10:${mm}:00.0000000Z`, Signature: `${type}${minute}` };
}

function image(minute: number): ClipboardEntry {
  return entry('image', 'AAAA', minute);
}

function sigs(entries: ClipboardEntry[]): string {
  return entries.map((e: ClipboardEntry) => e.Signature as string).join(',');
}

// A job that finishes when `release` is called, and logs when it starts.
class HeldJob {
  release: () => void = () => {};
  readonly done: Promise<void>;

  constructor(log: string[], name: string) {
    this.done = new Promise<void>((resolve: () => void) => {
      this.release = () => resolve();
    });
    log.push(`queued ${name}`);
  }
}

export default function linkPolicyTest() {
  describe('LinkPolicy', () => {
    it('ipCarriesEverything', 0, () => {
      expect(IP_LINK_POLICY.allows(entry('file', '{}', 1))).assertTrue();
      expect(IP_LINK_POLICY.carriesFiles).assertTrue();
      expect(IP_LINK_POLICY.headEntries([entry('file', '{}', 1)]).length).assertEqual(1);
    });

    it('aBleHeadListsFewerKeysAndTombstonesThanAnIpHead', 0, () => {
      expect(BLE_LINK_POLICY.headKeys).assertEqual(BLE_HEAD_KEYS);
      expect(BLE_LINK_POLICY.headDeleted).assertEqual(BLE_HEAD_DELETED);
      expect(IP_LINK_POLICY.headKeys).assertEqual(MAX_HEAD_KEYS_V2);
      expect(IP_LINK_POLICY.headDeleted).assertEqual(MAX_HEAD_DELETED);
    });

    it('bleCarriesTextOnly', 0, () => {
      expect(BLE_LINK_POLICY.carriesFiles).assertFalse();
      expect(BLE_LINK_POLICY.allows(entry('text', 'x'.repeat(5 * 1024 * 1024), 1))).assertTrue();
      expect(BLE_LINK_POLICY.allows(image(1))).assertFalse();
      expect(BLE_LINK_POLICY.allows(entry('file', '{}', 1))).assertFalse();
    });

    it('bleHeadListsOnlyText', 0, () => {
      const history: ClipboardEntry[] = [
        entry('text', 'a', 9), image(8), image(7), entry('file', '{}', 6), entry('text', 'b', 1),
      ];
      expect(sigs(BLE_LINK_POLICY.headEntries(history))).assertEqual('text9,text1');
    });

    it('bleAnswerHoldsOnlyTextUpToTheBudget', 0, () => {
      expect(ANSWER_TEXT_BYTES).assertEqual(4096);
      const half: string = 'x'.repeat(ANSWER_TEXT_BYTES / 2);
      const asked: ClipboardEntry[] = [
        image(9), image(8),
        entry('text', half, 6), entry('text', half, 5), entry('text', half, 4), entry('file', '{}', 3),
      ];
      expect(sigs(BLE_LINK_POLICY.answerEntries(asked))).assertEqual('text6,text5');
      expect(IP_LINK_POLICY.answerEntries(asked).length).assertEqual(asked.length);
    });

    it('bleAnswerKeepsTheNewestTextWhateverItsSize', 0, () => {
      const big: string = 'x'.repeat(ANSWER_TEXT_BYTES * 2);
      expect(sigs(BLE_LINK_POLICY.answerEntries([entry('text', 'small', 1), entry('text', big, 2)]))).assertEqual('text2');
    });
  });

  describe('LinkOutbox', () => {
    it('liveGoesBeforeWaitingHistoryWithOneLineInFlight', 0, async (done: Function) => {
      const log: string[] = [];
      const outbox: LinkOutbox = new LinkOutbox();
      const h1: HeldJob = new HeldJob(log, 'h1');
      const h2: HeldJob = new HeldJob(log, 'h2');
      const l1: HeldJob = new HeldJob(log, 'l1');
      const order: string[] = [];
      const all: Promise<void>[] = [
        outbox.push('history', () => { order.push('h1'); return h1.done; }),
        outbox.push('history', () => { order.push('h2'); return h2.done; }),
        outbox.push('live', () => { order.push('l1'); return l1.done; }),
      ];
      expect(order.join(',')).assertEqual('h1');
      h1.release();
      await all[0];
      await settle();
      expect(order.join(',')).assertEqual('h1,l1');
      l1.release();
      await all[2];
      await settle();
      h2.release();
      await all[1];
      expect(order.join(',')).assertEqual('h1,l1,h2');
      done();
    });

    it('aFailedLineDoesNotStopTheNext', 0, async (done: Function) => {
      const outbox: LinkOutbox = new LinkOutbox();
      let failed: boolean = false;
      await outbox.push('live', () => Promise.reject(new Error('gone'))).catch(() => { failed = true; });
      await outbox.push('live', () => Promise.resolve());
      expect(failed).assertTrue();
      done();
    });

    it('closeDropsWhatWaits', 0, async (done: Function) => {
      const outbox: LinkOutbox = new LinkOutbox();
      const log: string[] = [];
      const held: HeldJob = new HeldJob(log, 'a');
      const first: Promise<void> = outbox.push('live', () => held.done);
      let dropped: boolean = false;
      const second: Promise<void> = outbox.push('history', () => Promise.resolve()).catch(() => { dropped = true; });
      outbox.close();
      await second;
      expect(dropped).assertTrue();
      held.release();
      await first;
      let refused: boolean = false;
      await outbox.push('live', () => Promise.resolve()).catch(() => { refused = true; });
      expect(refused).assertTrue();
      done();
    });
  });
}
