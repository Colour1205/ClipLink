import { TitleBarSlot } from '../TitleBarSlot';
import { PAIRING_SWITCH_HEIGHT, PairingSwitch, PairingSwitchParams } from './PairingSwitch';

// Room above the switch (it sits a little below the title) and under it (the
// title bar clips its bottom slot, which cut the shadow off with less).
const SLOT_TOP: number = 6;
const SLOT_BOTTOM: number = 12;

export const PAIRING_HEADER_SLOT_HEIGHT: number = SLOT_TOP + PAIRING_SWITCH_HEIGHT + SLOT_BOTTOM;

// The global builder HDS gets through ComponentContent (one root node).
@Builder
function pairingHeaderSlotContent(params: PairingSwitchParams) {
  Column() {
    PairingSwitch({ params: params })
  }
  .width('100%')
  .height(PAIRING_HEADER_SLOT_HEIGHT)
  .padding({ top: SLOT_TOP, bottom: SLOT_BOTTOM })
  .alignItems(HorizontalAlign.Center)
  .clip(false)
}

// The slot for the pairing page's title bar. One for the page's life, in a
// plain field; see TitleBarSlot.
export function makePairingHeaderSlot(uiContext: UIContext, params: PairingSwitchParams): TitleBarSlot<PairingSwitchParams> {
  return new TitleBarSlot<PairingSwitchParams>(uiContext, wrapBuilder(pairingHeaderSlotContent), params,
    PAIRING_HEADER_SLOT_HEIGHT);
}
