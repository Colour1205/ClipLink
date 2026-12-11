import { Discoverability } from '../../identity/Discoverability';
import { DiscoverabilitySelect } from '../DiscoverabilitySelect';
import { TitleBarSlot } from '../TitleBarSlot';
import { PAIRING_SWITCH_HEIGHT, PairingSwitch, PairingSwitchParams } from './PairingSwitch';

// The small Select's capsule (ControlSize.SMALL) and the gap above it.
const CHIP_H: number = 28;
const CHIP_GAP: number = 8;
const EYE_VP: number = 18;
// Room above the switch (it sits a little below the title) and under the
// chip (the title bar clips its bottom slot, which cut the shadow off with less).
const SLOT_TOP: number = 6;
const SLOT_BOTTOM: number = 12;

export const PAIRING_HEADER_SLOT_HEIGHT: number = SLOT_TOP + PAIRING_SWITCH_HEIGHT + CHIP_GAP + CHIP_H + SLOT_BOTTOM;

// What the Discoverability chip follows: the mode, the page's accent, and
// what a pick does.
@Observed
export class DiscoverabilityChipParams {
  mode: Discoverability = 'on';
  accent: ResourceColor = $r('sys.color.brand');
  tint: ResourceColor = $r('sys.color.comp_background_tertiary');
  onPick: (mode: Discoverability) => void = () => {
  };
}

export class PairingHeaderParams {
  readonly pairing: PairingSwitchParams;
  readonly visibility: DiscoverabilityChipParams;

  constructor(pairing: PairingSwitchParams, visibility: DiscoverabilityChipParams) {
    this.pairing = pairing;
    this.visibility = visibility;
  }
}

// Discoverability under the switch: the mode in effect, shown and changed in
// one place. Off has the crossed eye, so a device nobody can find says so
// right where the user expects to be found. The eyes are Fluent UI System
// Icons' eye_24_regular and eye_off_24_regular, the glyphs Windows' own
// Discoverability setting shows.
@Component
struct DiscoverabilityChip {
  @ObjectLink params: DiscoverabilityChipParams;

  build() {
    Row({ space: 6 }) {
      Image(this.params.mode === 'off' ? $r('app.media.ic_settings_eye_off') : $r('app.media.ic_settings_eye'))
        .width(EYE_VP)
        .height(EYE_VP)
        .accessibilityLevel('no')
      DiscoverabilitySelect({
        mode: this.params.mode,
        accent: this.params.accent,
        tint: this.params.tint,
        compact: true,
        onPick: (mode: Discoverability) => { this.params.onPick(mode); },
      })
    }
    .height(CHIP_H)
    .alignItems(VerticalAlign.Center)
  }
}

// The global builder HDS gets through ComponentContent (one root node).
@Builder
function pairingHeaderSlotContent(params: PairingHeaderParams) {
  Column({ space: CHIP_GAP }) {
    PairingSwitch({ params: params.pairing })
    DiscoverabilityChip({ params: params.visibility })
  }
  .width('100%')
  .height(PAIRING_HEADER_SLOT_HEIGHT)
  .padding({ top: SLOT_TOP, bottom: SLOT_BOTTOM })
  .alignItems(HorizontalAlign.Center)
  .clip(false)
}

// The slot for the pairing page's title bar. One for the page's life, in a
// plain field; see TitleBarSlot.
export function makePairingHeaderSlot(uiContext: UIContext, params: PairingHeaderParams): TitleBarSlot<PairingHeaderParams> {
  return new TitleBarSlot<PairingHeaderParams>(uiContext, wrapBuilder(pairingHeaderSlotContent), params,
    PAIRING_HEADER_SLOT_HEIGHT);
}
