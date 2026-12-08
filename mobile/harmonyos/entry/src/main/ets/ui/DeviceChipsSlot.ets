import { DeviceChips, CHIP_HEIGHT } from './DeviceChips';
import { DeviceChoices } from './DeviceChoices';
import { TitleBarSlot } from './TitleBarSlot';

// Room under the chips inside the slot: the title bar clips its bottom slot,
// and less than this cut the glass pills' shadow off in a straight line
// (AnyWallet, SGT-AL10).
const SLOT_BOTTOM: number = 12;
// Room above the chips, so they sit a little below the title.
const SLOT_TOP: number = 6;

// The slot's fixed height: the chips row and the room above and under it. The Synced
// list starts this much lower whenever the chips show (see syncedTopClearance).
export const DEVICE_CHIPS_SLOT_HEIGHT: number = SLOT_TOP + CHIP_HEIGHT + SLOT_BOTTOM;

// What the slot's own builder gets: the shared device choices.
export class DeviceChipsParams {
  choices: DeviceChoices;

  constructor(choices: DeviceChoices) {
    this.choices = choices;
  }
}

// The global builder HDS gets through ComponentContent (one root node).
@Builder
function deviceChipsSlotContent(params: DeviceChipsParams) {
  Column() {
    DeviceChips({ choices: params.choices })
  }
  .width('100%')
  .height(DEVICE_CHIPS_SLOT_HEIGHT)
  .padding({ top: SLOT_TOP, bottom: SLOT_BOTTOM })
  .clip(false)
}

// A title bar slot holding Synced's device chips. One per title bar (the one
// column and the split each have their own), all showing the same choices.
export function makeDeviceChipsSlot(uiContext: UIContext, choices: DeviceChoices): TitleBarSlot<DeviceChipsParams> {
  return new TitleBarSlot<DeviceChipsParams>(uiContext, wrapBuilder(deviceChipsSlotContent), new DeviceChipsParams(choices),
    DEVICE_CHIPS_SLOT_HEIGHT);
}
