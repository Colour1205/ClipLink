// The root tabs, by their Tabs index, and which of the wide window's sidebar
// rows is selected. Plain code with no ArkUI in it, so entry/src/test can run it.
import { ALL_DEVICES } from './DeviceSources';

export const SYNCED_TAB: number = 0;
export const DEVICES_TAB: number = 1;
export const ME_TAB: number = 2;
export const ROOT_TABS: number[] = [SYNCED_TAB, DEVICES_TAB, ME_TAB];

// Whether a sidebar tab row is the selected one: exactly one row is. The
// Synced row is selected only while Synced shows every device; narrowed to one,
// that device's row is selected instead.
export function sidebarTabSelected(rowTab: number, shownTab: number, filterId: string): boolean {
  if (rowTab === SYNCED_TAB) return shownTab === SYNCED_TAB && filterId === ALL_DEVICES;
  return rowTab === shownTab;
}

// Whether a sidebar device row is the selected one: Synced is showing, narrowed
// to that device.
export function sidebarDeviceSelected(deviceId: string, shownTab: number, filterId: string): boolean {
  return shownTab === SYNCED_TAB && filterId !== ALL_DEVICES && filterId === deviceId;
}
