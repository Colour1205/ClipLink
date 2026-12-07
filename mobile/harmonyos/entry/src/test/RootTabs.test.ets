import { describe, it, expect } from '@ohos/hypium';
import { ALL_DEVICES } from '../main/ets/synced/DeviceSources';
import {
  DEVICES_TAB, ME_TAB, ROOT_TABS, SYNCED_TAB, sidebarDeviceSelected, sidebarTabSelected
} from '../main/ets/synced/RootTabs';

// The root tabs and the wide window's sidebar selection.
export default function rootTabsTest() {
  describe('RootTabs', () => {
    it('listsTheTabsInTabsOrder', 0, () => {
      expect(ROOT_TABS.join(',')).assertEqual(`${SYNCED_TAB},${DEVICES_TAB},${ME_TAB}`);
      expect(ROOT_TABS.join(',')).assertEqual('0,1,2');
    });

    it('selectsExactlyOneSidebarRow', 0, () => {
      expect(sidebarTabSelected(SYNCED_TAB, SYNCED_TAB, ALL_DEVICES)).assertTrue();
      expect(sidebarTabSelected(SYNCED_TAB, SYNCED_TAB, 'pc')).assertFalse();
      expect(sidebarDeviceSelected('pc', SYNCED_TAB, 'pc')).assertTrue();
      expect(sidebarDeviceSelected('pc', DEVICES_TAB, 'pc')).assertFalse();
      expect(sidebarTabSelected(DEVICES_TAB, DEVICES_TAB, 'pc')).assertTrue();
      expect(sidebarTabSelected(ME_TAB, DEVICES_TAB, ALL_DEVICES)).assertFalse();
      expect(sidebarDeviceSelected('pc', SYNCED_TAB, ALL_DEVICES)).assertFalse();
    });
  });
}
