import { describe, it, expect } from '@ohos/hypium';
import { dialAnswer } from '../main/ets/networking/DialAnswer';

const OLD_LAPTOP: string = 'AQIDBAUGBwgJCgsMDQ4PEA==';
const NEW_TABLET: string = 'EA8ODQwLCgkIBwYFBAMCAQ==';

// Who may answer a dial made here (see DialAnswer).
export default function dialAnswerTest() {
  describe('DialAnswer', () => {
    it('keepsTheDeviceAnAutomaticDialWasFor', 0, () => {
      expect(dialAnswer(OLD_LAPTOP, OLD_LAPTOP)).assertEqual('keep');
    });

    // DHCP gave the old address to someone else: no pairing request for it.
    it('dropsAnyoneElseAnsweringAnAutomaticDial', 0, () => {
      expect(dialAnswer(OLD_LAPTOP, NEW_TABLET)).assertEqual('drop');
    });

    it('keepsWhoeverAnswersADialTheUserStarted', 0, () => {
      expect(dialAnswer(null, NEW_TABLET)).assertEqual('keep');
    });
  });
}
