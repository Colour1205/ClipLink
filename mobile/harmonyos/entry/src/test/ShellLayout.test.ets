import { describe, it, expect } from '@ohos/hypium';
import {
  PASTE_DOCK_ROOM_VP, SIDEBAR_END_CLEARANCE_VP, SIDEBAR_WIDE_WIDTH_VP, SIDEBAR_WIDTH_VP, TAB_PILL_CLEARANCE_VP, bottomNavClearance,
  contentWidthVp, sidebarShown, sidebarWidthVp, syncedBottomClearance
} from '../main/ets/synced/ShellLayout';

// Where the navigation lives for a window width, and the room left for it.
export default function shellLayoutTest() {
  describe('ShellLayout', () => {
    it('showsTheSidebarFrom840vp', 0, () => {
      expect(sidebarShown(839)).assertFalse();
      expect(sidebarShown(840)).assertTrue();
      expect(sidebarWidthVp(600)).assertEqual(0);
      expect(sidebarWidthVp(840)).assertEqual(SIDEBAR_WIDTH_VP);
      expect(sidebarWidthVp(1440)).assertEqual(SIDEBAR_WIDE_WIDTH_VP);
    });

    it('leavesTheSplitItsTwoPanesBesideTheSidebar', 0, () => {
      expect(contentWidthVp(700)).assertEqual(700);
      // 840 - 200 = 640: two 320 vp panes still fit.
      expect(contentWidthVp(840)).assertEqual(640);
    });

    it('dropsThePillRoomWhenTheSidebarIsShown', 0, () => {
      expect(bottomNavClearance(false)).assertEqual(TAB_PILL_CLEARANCE_VP);
      expect(bottomNavClearance(true)).assertEqual(SIDEBAR_END_CLEARANCE_VP);
      expect(syncedBottomClearance(false)).assertEqual(190);
      expect(syncedBottomClearance(true)).assertEqual(SIDEBAR_END_CLEARANCE_VP + PASTE_DOCK_ROOM_VP);
    });
  });
}
