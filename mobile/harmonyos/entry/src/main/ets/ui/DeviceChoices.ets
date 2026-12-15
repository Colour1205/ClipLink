import { ALL_DEVICES } from '../synced/DeviceSources';
import { DeviceChoice, sameChoices, sameIdSet } from '../synced/DeviceChoiceModel';

// The devices to choose from, the chosen one and which are online, shared by
// the phone's device chips (in the title bar's slot, a separate node tree)
// and the wide window's sidebar. The page sets it when what it is built from
// changes; each field is assigned only when it really changed, so a chip
// redraws only for what moved. Chips and rows are keyed by id, so a device
// coming online changes its dot in place.
@Observed
export class DeviceChoices {
  choices: DeviceChoice[] = [];
  selected: string = ALL_DEVICES;
  online: string[] = [];
  onSelect: (id: string) => void = (id: string) => {
  };

  setChoices(choices: DeviceChoice[]): void {
    if (!sameChoices(choices, this.choices)) this.choices = choices;
  }

  setSelected(id: string): void {
    if (id !== this.selected) this.selected = id;
  }

  setOnline(ids: string[]): void {
    if (!sameIdSet(ids, this.online)) this.online = ids;
  }

  isOnline(id: string): boolean {
    return this.online.includes(id);
  }
}

// The status dot's colour: green online, grey offline.
export function onlineDotColor(online: boolean): Resource {
  return online ? $r('app.color.device_online') : $r('app.color.device_offline');
}
