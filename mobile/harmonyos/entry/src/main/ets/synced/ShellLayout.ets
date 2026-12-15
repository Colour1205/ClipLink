// Where the app's navigation lives for a window width, and the room content
// leaves at the bottom for it. Plain code with no ArkUI in it, so
// entry/src/test can run it.
//
// Below SIDEBAR_MIN_WINDOW_VP the root tabs are the floating glass tab bar
// (and Synced's device chips sit under its title); from there up a sidebar
// holds the tabs and the devices, and the tab bar is hidden.

// From this window width (vp) the sidebar replaces the floating tab bar.
export const SIDEBAR_MIN_WINDOW_VP: number = 840;
// From this window width (vp) the sidebar is wider.
export const SIDEBAR_WIDE_WINDOW_VP: number = 1440;
export const SIDEBAR_WIDTH_VP: number = 200;
export const SIDEBAR_WIDE_WIDTH_VP: number = 240;

// What a scrollable reserves at the bottom so its last item can settle clear
// of the floating tab pill (content still scrolls through it).
export const TAB_PILL_CLEARANCE_VP: number = 84;
// The same with the sidebar instead: no pill, only some air.
export const SIDEBAR_END_CLEARANCE_VP: number = 16;
// What the Synced paste dock adds on top: the dock sits 10 vp above the pill
// room, the Paste / picker pill is about 76 vp tall with its padding, and the
// last card needs some air above it.
export const PASTE_DOCK_ROOM_VP: number = 106;

export function sidebarShown(windowWidthVp: number): boolean {
  return windowWidthVp >= SIDEBAR_MIN_WINDOW_VP;
}

// The sidebar's width, 0 when it is not shown.
export function sidebarWidthVp(windowWidthVp: number): number {
  if (!sidebarShown(windowWidthVp)) return 0;
  return windowWidthVp >= SIDEBAR_WIDE_WINDOW_VP ? SIDEBAR_WIDE_WIDTH_VP : SIDEBAR_WIDTH_VP;
}

// The width left for the page beside the sidebar.
export function contentWidthVp(windowWidthVp: number): number {
  return Math.max(0, windowWidthVp - sidebarWidthVp(windowWidthVp));
}

// The one bottom clearance every page reserves for the navigation under it:
// the tab pill's room, or a little air when the sidebar has replaced the pill.
export function bottomNavClearance(sidebar: boolean): number {
  return sidebar ? SIDEBAR_END_CLEARANCE_VP : TAB_PILL_CLEARANCE_VP;
}

// The Synced list's bottom clearance: the navigation's, plus the paste dock.
export function syncedBottomClearance(sidebar: boolean): number {
  return bottomNavClearance(sidebar) + PASTE_DOCK_ROOM_VP;
}
