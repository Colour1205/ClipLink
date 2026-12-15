import { GlassPill } from '../GlassPill';
import { MATERIAL_KEY, REDUCE_MOTION_KEY, spring } from '../Motion';
import { TitleBarSlot } from '../TitleBarSlot';

// The pairing page's two views, by their place in the switch.
export const PAIRING_NEARBY: number = 0;
export const PAIRING_THIS_DEVICE: number = 1;

const SEGMENT_W: number = 144;
const BAR_H: number = 44;
// The picked item's capsule sits this far inside the bar.
const INSET: number = 4;
const BAR_W: number = 2 * SEGMENT_W + 2 * INSET;
const KNOB_H: number = BAR_H - 2 * INSET;
const LABEL_FP: number = 16;
const SYMBOL_FP: number = 18;
// Room above the bar (it sits a little below the title) and under it (the
// title bar clips its bottom slot, which cut the shadow off with less).
const SLOT_TOP: number = 6;
const SLOT_BOTTOM: number = 12;

export const PAIRING_SWITCH_SLOT_HEIGHT: number = SLOT_TOP + BAR_H + SLOT_BOTTOM;

// What the slot follows: the view shown, the page's accent, and what a pick does.
@Observed
export class PairingSwitchParams {
  index: number = PAIRING_NEARBY;
  accent: ResourceColor = $r('sys.color.brand');
  onPick: (index: number) => void = () => {
  };
}

class Segment {
  readonly symbol: Resource;
  readonly label: Resource;

  constructor(symbol: Resource, label: Resource) {
    this.symbol = symbol;
    this.label = label;
  }
}

const SEGMENTS: Segment[] = [
  new Segment($r('sys.symbol.dot_radiowaves_left_and_right'), $r('app.string.pairing_nearby')),
  new Segment($r('sys.symbol.qrcode'), $r('app.string.pairing_this_device')),
];

// "Nearby" | "This device" under the pairing page's title, drawn as Notes
// draws its switch: a light capsule with a hairline and a soft shadow (glass
// where the device renders the material), the picked item on an inner grey
// capsule that slides over, its symbol and label in the accent. The system
// segmented controls (SegmentButtonV2) stack a symbol over its label, so this
// one is drawn here to keep them side by side.
@Component
struct PairingSwitch {
  @ObjectLink params: PairingSwitchParams;
  @StorageProp(MATERIAL_KEY) material: boolean = false;
  @StorageProp(REDUCE_MOTION_KEY) reduceMotion: boolean = false;
  // Taken from the page once; after that the switch keeps its own pick.
  @State private picked: number = PAIRING_NEARBY;

  aboutToAppear(): void {
    this.picked = this.params.index;
  }

  private pick(index: number): void {
    if (index === this.picked) return;
    this.getUIContext().animateTo(spring(this.reduceMotion), () => {
      this.picked = index;
    });
    this.params.onPick(index);
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      if (this.material) {
        GlassPill({ pillWidth: BAR_W, pillHeight: BAR_H })
      }
      Row()
        .width(SEGMENT_W)
        .height(KNOB_H)
        .borderRadius(KNOB_H / 2)
        .backgroundColor($r('sys.color.comp_background_tertiary'))
        .translate({ x: INSET + this.picked * SEGMENT_W })
      Row() {
        ForEach(SEGMENTS, (segment: Segment, index: number) => {
          this.item(segment, index)
        }, (segment: Segment, index: number) => `${index}`)
      }
      .padding({ left: INSET, right: INSET })
    }
    .width(BAR_W)
    .height(BAR_H)
    .borderRadius(BAR_H / 2)
    .backgroundColor(this.material ? Color.Transparent : $r('sys.color.comp_background_primary'))
    // The glass brings its own rim and shadow; the solid capsule gets both.
    .border(this.material ? { width: 0 } : { width: 0.5, color: $r('sys.color.comp_divider') })
    .shadow(this.material ? { radius: 0 } : ShadowStyle.OUTER_DEFAULT_SM)
    .clip(false)
  }

  @Builder
  item(segment: Segment, index: number) {
    Row({ space: 6 }) {
      SymbolGlyph(segment.symbol)
        .fontSize(SYMBOL_FP)
        .fontColor([this.ink(index)])
      Text(segment.label)
        .fontSize(LABEL_FP)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.ink(index))
        .maxFontScale(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width(SEGMENT_W)
    .height(KNOB_H)
    .justifyContent(FlexAlign.Center)
    .accessibilityGroup(true)
    .accessibilitySelected(index === this.picked)
    .onClick(() => {
      this.pick(index);
    })
  }

  private ink(index: number): ResourceColor {
    return index === this.picked ? this.params.accent : $r('sys.color.font_secondary');
  }
}

// The global builder HDS gets through ComponentContent (one root node).
@Builder
function pairingSwitchSlotContent(params: PairingSwitchParams) {
  Column() {
    PairingSwitch({ params: params })
  }
  .width('100%')
  .height(PAIRING_SWITCH_SLOT_HEIGHT)
  .padding({ top: SLOT_TOP, bottom: SLOT_BOTTOM })
  .alignItems(HorizontalAlign.Center)
  .clip(false)
}

// The slot for the pairing page's title bar. One for the page's life, in a
// plain field; see TitleBarSlot.
export function makePairingSwitchSlot(uiContext: UIContext, params: PairingSwitchParams): TitleBarSlot<PairingSwitchParams> {
  return new TitleBarSlot<PairingSwitchParams>(uiContext, wrapBuilder(pairingSwitchSlotContent), params,
    PAIRING_SWITCH_SLOT_HEIGHT);
}
