import { describe, it, expect } from '@ohos/hypium';
import { autoConnectActive, autoConnectAtFirstRun, autoConnectStep } from '../main/ets/identity/AutoConnect';

// Auto connect's switch: what it starts as, when the passcode is in use, and
// what a flip does.
export default function autoConnectTest() {
  describe('AutoConnect', () => {
    it('startsOnOnlyForSomeoneWithAPasscode', 0, () => {
      expect(autoConnectAtFirstRun(true)).assertTrue();
      expect(autoConnectAtFirstRun(false)).assertFalse();
    });

    it('usesThePasscodeOnlyWhenOnAndSet', 0, () => {
      expect(autoConnectActive(true, true)).assertTrue();
      expect(autoConnectActive(false, true)).assertFalse();
      expect(autoConnectActive(true, false)).assertFalse();
      expect(autoConnectActive(false, false)).assertFalse();
    });

    it('asksForAPasscodeBeforeTurningOnWithoutOne', 0, () => {
      expect(autoConnectStep(true, true)).assertEqual('enable');
      expect(autoConnectStep(true, false)).assertEqual('ask-passcode');
      expect(autoConnectStep(false, true)).assertEqual('disable');
      expect(autoConnectStep(false, false)).assertEqual('disable');
    });
  });
}
