import { describe, it, expect } from '@ohos/hypium';
import { ClipboardEntry } from '../main/ets/crypto/Signing';
import {
  ANSWER_TEXT_BYTES, BLE_HEAD_DELETED, BLE_HEAD_KEYS, BleLinkPolicy, IP_LINK_POLICY, base64RawBytes
} from '../main/ets/networking/LinkPolicy';
import { MAX_HEAD_DELETED, MAX_HEAD_KEYS_V2 } from '../main/ets/networking/SyncProtocol';
import {
  LinkRate, MAX_CAP_BYTES, MEASURED_LINE_BYTES, MIN_CAP_BYTES, PeerRates, START_CAP_BYTES
} from '../main/ets/networking/LinkRate';
import { LinkOutbox } from '../main/ets/networking/LinkOutbox';

const KIB: number = 1024;

function settle(): Promise<void> {
  return new Promise<void>((resolve: () => void) => { setTimeout(resolve, 0); });
}

function entry(type: string, content: string, minute: number): ClipboardEntry {
  const mm: string = minute < 10 ? `0${minute}` : `${minute}`;
  return { Content: content, Type: type, DeviceId: 'd', Timestamp: `2026-01-01T10:${mm}:00.0000000Z`, Signature: `${type}${minute}` };
}

// An image whose raw size is `bytes` (a multiple of 3).
function image(bytes: number, minute: number): ClipboardEntry {
  return entry('image', 'A'.repeat(bytes / 3 * 4), minute);
}

function sigs(entries: ClipboardEntry[]): string {
  return entries.map((e: ClipboardEntry) => e.Signature as string).join(',');
}

// A job that finishes when `release` is called, and logs when it starts.
class HeldJob {
  release: () => void = () => {};
  readonly done: Promise<number>;

  constructor(log: string[], name: string, bytes: number) {
    this.done = new Promise<number>((resolve: (n: number) => void) => {
      this.release = () => resolve(bytes);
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
      const ble: BleLinkPolicy = new BleLinkPolicy(new LinkRate());
      expect(ble.headKeys).assertEqual(BLE_HEAD_KEYS);
      expect(ble.headDeleted).assertEqual(BLE_HEAD_DELETED);
      expect(IP_LINK_POLICY.headKeys).assertEqual(MAX_HEAD_KEYS_V2);
      expect(IP_LINK_POLICY.headDeleted).assertEqual(MAX_HEAD_DELETED);
    });

    it('rawBytesOfBase64', 0, () => {
      expect(base64RawBytes('')).assertEqual(0);
      expect(base64RawBytes('QQ==')).assertEqual(1);
      expect(base64RawBytes('QUI=')).assertEqual(2);
      expect(base64RawBytes('QUJD')).assertEqual(3);
    });

    it('bleCarriesTextAndImagesUnderTheCapNeverFiles', 0, () => {
      const policy: BleLinkPolicy = new BleLinkPolicy(new LinkRate());
      expect(policy.carriesFiles).assertFalse();
      expect(policy.allows(entry('text', 'x'.repeat(5 * 1024 * 1024), 1))).assertTrue();
      expect(policy.allows(image(START_CAP_BYTES - 1, 1))).assertTrue();
      expect(policy.allows(image(START_CAP_BYTES + 2, 1))).assertFalse();
      expect(policy.allows(entry('file', '{}', 1))).assertFalse();
    });

    it('bleHeadListsTextAndTheNewestImageThatFits', 0, () => {
      const policy: BleLinkPolicy = new BleLinkPolicy(new LinkRate());
      const history: ClipboardEntry[] = [
        entry('text', 'a', 9), image(3 * 1024 * 1024, 8), image(3 * KIB, 7), entry('file', '{}', 6),
        image(6 * KIB, 5), entry('text', 'b', 1),
      ];
      expect(sigs(policy.headEntries(history))).assertEqual('text9,image7,text1');
    });

    it('bleAnswerHoldsOnePictureAndTextUpToTheBudget', 0, () => {
      expect(ANSWER_TEXT_BYTES).assertEqual(4096);
      const policy: BleLinkPolicy = new BleLinkPolicy(new LinkRate());
      const half: string = 'x'.repeat(ANSWER_TEXT_BYTES / 2);
      const asked: ClipboardEntry[] = [
        image(3 * KIB, 9), image(3 * KIB, 8), image(3 * KIB, 7),
        entry('text', half, 6), entry('text', half, 5), entry('text', half, 4), entry('file', '{}', 3),
      ];
      expect(sigs(policy.answerEntries(asked))).assertEqual('image9,text6,text5');
      expect(IP_LINK_POLICY.answerEntries(asked).length).assertEqual(asked.length);
    });

    it('bleAnswerKeepsTheNewestTextWhateverItsSize', 0, () => {
      const policy: BleLinkPolicy = new BleLinkPolicy(new LinkRate());
      const big: string = 'x'.repeat(ANSWER_TEXT_BYTES * 2);
      expect(sigs(policy.answerEntries([entry('text', 'small', 1), entry('text', big, 2)]))).assertEqual('text2');
    });

    it('capFollowsTheMeasuredRate', 0, () => {
      const rate: LinkRate = new LinkRate();
      expect(rate.capBytes).assertEqual(START_CAP_BYTES);
      rate.add(MEASURED_LINE_BYTES - 1, 1);
      expect(rate.rate).assertEqual(-1);
      // 45 KB/s: 45000 x 40 / 1.8 = 1,000,000 bytes.
      rate.add(45000, 1000);
      expect(rate.capBytes).assertEqual(1000000);
      expect(new LinkRate(1000).capBytes).assertEqual(MIN_CAP_BYTES);
      expect(new LinkRate(10 * 1024 * 1024).capBytes).assertEqual(MAX_CAP_BYTES);
    });

    it('rateIsAnEwma', 0, () => {
      const rate: LinkRate = new LinkRate(10000);
      rate.add(20000, 1000);
      expect(rate.rate).assertEqual(13000);
    });

    it('aPeersNextLinkStartsFromItsLastRate', 0, () => {
      const rates: PeerRates = new PeerRates();
      expect(rates.start('pc').rate).assertEqual(-1);
      const rate: LinkRate = rates.start('pc');
      rate.add(45000, 1000);
      rates.remember('pc', rate);
      expect(rates.start('pc').capBytes).assertEqual(1000000);
      expect(rates.start('phone').capBytes).assertEqual(START_CAP_BYTES);
    });
  });

  describe('LinkOutbox', () => {
    it('liveGoesBeforeWaitingHistoryWithOneLineInFlight', 0, async (done: Function) => {
      const log: string[] = [];
      const sent: string[] = [];
      const outbox: LinkOutbox = new LinkOutbox((bytes: number, ms: number) => { sent.push(`${bytes}`); }, () => 0);
      const h1: HeldJob = new HeldJob(log, 'h1', 1);
      const h2: HeldJob = new HeldJob(log, 'h2', 2);
      const l1: HeldJob = new HeldJob(log, 'l1', 3);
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
      expect(sent.join(',')).assertEqual('1,3,2');
      done();
    });

    it('aFailedLineDoesNotStopTheNext', 0, async (done: Function) => {
      const outbox: LinkOutbox = new LinkOutbox(() => {}, () => 0);
      let failed: boolean = false;
      await outbox.push('live', () => Promise.reject(new Error('gone'))).catch(() => { failed = true; });
      await outbox.push('live', () => Promise.resolve(1));
      expect(failed).assertTrue();
      done();
    });

    it('closeDropsWhatWaits', 0, async (done: Function) => {
      const outbox: LinkOutbox = new LinkOutbox(() => {}, () => 0);
      const log: string[] = [];
      const held: HeldJob = new HeldJob(log, 'a', 1);
      const first: Promise<void> = outbox.push('live', () => held.done);
      let dropped: boolean = false;
      const second: Promise<void> = outbox.push('history', () => Promise.resolve(1)).catch(() => { dropped = true; });
      outbox.close();
      await second;
      expect(dropped).assertTrue();
      held.release();
      await first;
      let refused: boolean = false;
      await outbox.push('live', () => Promise.resolve(1)).catch(() => { refused = true; });
      expect(refused).assertTrue();
      done();
    });
  });
}
