import {
  ALL_DEVICES, DeviceFilterMemo, DeviceSourcesMemo, DeviceTagged, KnownDevice, resolveDeviceFilter
} from '../synced/DeviceSources';
import { DeviceChoices } from './DeviceChoices';
import { DeviceChoice, DeviceKind } from '../synced/DeviceChoiceModel';
import { DeviceChipsParams, makeDeviceChipsSlot } from './DeviceChipsSlot';
import { TitleBarSlot } from './TitleBarSlot';

// What the page tells the host about each device when the choices are drawn.
export interface DeviceLabels {
  labelOf: (id: string) => string;
  onlineOf: (id: string) => boolean;
}

// Everything behind Synced's device filter that is not the page's own state:
// the cached source list and narrowed list (so neither is a new array per
// draw), the choices the chips and the sidebar show, and the title bars'
// chip slots. The page keeps the chosen filter as state and asks this for the
// rest.
export class DeviceFilterHost<T extends DeviceTagged, K> {
  readonly choices: DeviceChoices = new DeviceChoices();
  private readonly sourcesMemo: DeviceSourcesMemo<T, K> = new DeviceSourcesMemo<T, K>();
  private readonly filterMemo: DeviceFilterMemo<T> = new DeviceFilterMemo<T>();
  // One slot per title bar: the one-column page's and the split's.
  private oneColumnSlot: TitleBarSlot<DeviceChipsParams> | null = null;
  private splitSlot: TitleBarSlot<DeviceChipsParams> | null = null;

  // Makes the slots (they need the page's UIContext) and routes a tap on a
  // chip or a device row to the page.
  attach(uiContext: UIContext, onSelect: (id: string) => void): void {
    this.choices.onSelect = onSelect;
    this.oneColumnSlot = makeDeviceChipsSlot(uiContext, this.choices);
    this.splitSlot = makeDeviceChipsSlot(uiContext, this.choices);
  }

  sources(items: T[], ownId: string, known: K[], toKnown: (source: K[]) => KnownDevice[]): string[] {
    return this.sourcesMemo.sources(items, ownId, known, toKnown);
  }

  // The list narrowed to the filter in effect (All when its device is gone):
  // the same array for as long as the list and the filter stay the same.
  filtered(items: T[], filterId: string, sources: string[]): T[] {
    return this.filterMemo.filter(items, resolveDeviceFilter(filterId, sources));
  }

  // Brings the chips and the sidebar rows up to date. Only what changed is
  // assigned (see DeviceChoices), so a device coming online redraws its dot.
  refresh(sources: string[], ownId: string, filterId: string, labels: DeviceLabels, allLabel: string): void {
    const choices: DeviceChoice[] = sources.map((id: string): DeviceChoice => {
      if (id === ALL_DEVICES) return { id: id, label: allLabel, kind: DeviceKind.ALL };
      return { id: id, label: labels.labelOf(id), kind: id === ownId ? DeviceKind.OWN : DeviceKind.PEER };
    });
    this.choices.setChoices(choices);
    this.choices.setSelected(resolveDeviceFilter(filterId, sources));
    this.choices.setOnline(sources.filter((id: string) => id !== ALL_DEVICES && id !== ownId && labels.onlineOf(id)));
  }

  // The title bar's bottom slot for the chips; null when they are not shown.
  slotFor(split: boolean, shown: boolean): TitleBarSlot<DeviceChipsParams> | null {
    if (!shown) return null;
    return split ? this.splitSlot : this.oneColumnSlot;
  }

  updateConfiguration(): void {
    this.oneColumnSlot?.updateConfiguration();
    this.splitSlot?.updateConfiguration();
  }

  dispose(): void {
    this.oneColumnSlot?.dispose();
    this.splitSlot?.dispose();
    this.oneColumnSlot = null;
    this.splitSlot = null;
  }
}
