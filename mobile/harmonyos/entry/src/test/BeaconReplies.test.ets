import { describe, it, expect } from '@ohos/hypium';
import { BeaconReplies, REPLY_GAP_MS } from '../main/ets/networking/BeaconReplies';

export default function beaconRepliesTest() {
  describe('BeaconReplies', () => {
    it('answersOncePerGap', 0, () => {
      const r = new BeaconReplies();
      expect(r.shouldReply('192.168.2.25', 1000)).assertTrue();
      expect(r.shouldReply('192.168.2.25', 1000 + REPLY_GAP_MS - 1)).assertFalse();
      expect(r.shouldReply('192.168.2.25', 1000 + REPLY_GAP_MS)).assertTrue();
    });
    it('sendersAreSeparate', 0, () => {
      const r = new BeaconReplies();
      expect(r.shouldReply('10.0.0.1', 0)).assertTrue();
      expect(r.shouldReply('10.0.0.2', 0)).assertTrue();
      expect(r.shouldReply('10.0.0.1', 5)).assertFalse();
    });
    it('emptySenderIgnored', 0, () => {
      expect(new BeaconReplies().shouldReply('', 0)).assertFalse();
    });
    it('boundedAndStillAnswersNewSenders', 0, () => {
      const r = new BeaconReplies();
      for (let i = 0; i < 64; i++) expect(r.shouldReply(`10.0.1.${i}`, 0)).assertTrue();
      expect(r.shouldReply('10.0.2.1', 0)).assertTrue();
    });
    it('clearForgets', 0, () => {
      const r = new BeaconReplies();
      r.shouldReply('10.0.0.1', 0);
      r.clear();
      expect(r.shouldReply('10.0.0.1', 1)).assertTrue();
    });
  });
}
