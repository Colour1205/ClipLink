import { abilityDelegatorRegistry } from '@kit.TestKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { describe, it, expect } from '@ohos/hypium';

// On-device only: which plural forms the resource manager finds depends on
// the OS build and the device language. Every plural the app has, for the
// counts the app can pass it (0 included: a stack that has just popped).
const PLURALS: string[] = ['devices_connected_count', 'notif_received_many_title', 'devices_count',
  'share_what_files', 'share_what_files_and_text', 'share_too_large', 'share_folders_skipped',
  'share_unreadable', 'share_own_items', 'stack_expand_name'];
const COUNTS: number[] = [0, 1, 2, 5];

export default function pluralsDeviceTest() {
  describe('PluralsDevice', () => {
    it('everyPluralResolves', 0, () => {
      const app = abilityDelegatorRegistry.getAbilityDelegator().getAppContext();
      const res = app.createModuleContext('entry').resourceManager;
      const failed: string[] = [];
      for (const name of PLURALS) {
        for (const count of COUNTS) {
          try {
            const text = res.getIntPluralStringByNameSync(name, count, count);
            if (text.length === 0) failed.push(`${name}(${count}): empty`);
          } catch (e) {
            failed.push(`${name}(${count}): ${(e as BusinessError).code}`);
          }
        }
      }
      console.info(`PluralsDevice failed: ${JSON.stringify(failed)}`);
      expect(JSON.stringify(failed)).assertEqual('[]');
    });
    it('appLevelContextProbe', 0, () => {
      const app = abilityDelegatorRegistry.getAbilityDelegator().getAppContext().getApplicationContext();
      let outcome = 'ok';
      try {
        app.resourceManager.getIntPluralStringByNameSync('stack_expand_name', 2, 2);
      } catch (e) {
        outcome = `${(e as BusinessError).code}`;
      }
      console.info(`PluralsDevice appLevel: ${outcome}`);
      expect(outcome.length > 0).assertTrue();
    });
  });
}
