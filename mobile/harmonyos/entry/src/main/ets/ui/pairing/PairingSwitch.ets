import { SymbolGlyphModifier } from '@kit.ArkUI';
import { HdsTabs } from '@kit.UIDesignKit';
import { GLASS_SHADOW_ROOM, glassTabsStyle } from '../GlassPill';
import { MATERIAL_KEY } from '../Motion';
import { TitleBarSlot } from '../TitleBarSlot';

// The pairing page's two views, by their place in the switch.
export const PAIRING_NEARBY: number = 0;
export const PAIRING_THIS_DEVICE: number = 1;

// One segment's width and the bar's height.
const SEGMENT_W: number = 148;
const BAR_H: number = 40;
const BAR_W: number = 2 * SEGMENT_W;
// Room above the bar (it sits a little below the title) and under it (the
// title bar clips its bottom slot, which cut the glass's shadow off with less).
const SLOT_TOP: number = 6;
const SLOT_BOTTOM: number = 12;

export const PAIRING_SWITCH_SLOT_HEIGHT: number = SLOT_TOP + BAR_H + SLOT_BOTTOM;

// What the slot follows: the view shown, and what a pick does.
@Observed
export class PairingSwitchParams {
  index: number = PAIRING_NEARBY;
  onPick: (index: number) => void = () => {
  };
}

// "Nearby" | "This device" under the pairing page's title: a two-tab HdsTabs
// whose floating bar is the liquid glass (no HDS title bar option holds tabs
// or a segmented control in SDK 26.0.0.105). The tabs' own contents are
// empty; the page draws the view the switch names.
@Component
struct PairingSwitch {
  @ObjectLink params: PairingSwitchParams;
  @StorageProp(MATERIAL_KEY) material: boolean = false;
  // Built once: a fresh style on each re-render (a pick) lost the label font.
  private readonly nearbyBar: BottomTabBarStyle =
    segment($r('sys.symbol.dot_radiowaves_left_and_right'), $r('app.string.pairing_nearby'));
  private readonly thisDeviceBar: BottomTabBarStyle =
    segment($r('sys.symbol.qrcode'), $r('app.string.pairing_this_device'));
  // The tabs keep their own pick after the first: handing a pick back in
  // rebuilt the bar with the default (10 fp) labels.
  private startIndex: number = PAIRING_NEARBY;

  aboutToAppear(): void {
    this.startIndex = this.params.index;
  }

  build() {
    Stack() {
      // Without the material the floating bar is see-through: a solid capsule.
      if (!this.material) {
        Row()
          .width(BAR_W)
          .height(BAR_H)
          .borderRadius(BAR_H / 2)
          .backgroundColor($r('sys.color.comp_background_primary'))
          .shadow(ShadowStyle.OUTER_DEFAULT_XS)
      }
      HdsTabs({ barPosition: BarPosition.End, index: this.startIndex }) {
        TabContent() {
        }
        .tabBar(this.nearbyBar)
        TabContent() {
        }
        .tabBar(this.thisDeviceBar)
      }
      .scrollable(false)
      .barOverlap(true)
      .barHeight(BAR_H)
      .animationDuration(0)
      .barFloatingStyle(glassTabsStyle(this.material, BAR_W, GLASS_SHADOW_ROOM))
      .width(BAR_W + 2 * GLASS_SHADOW_ROOM)
      .height(BAR_H + 2 * GLASS_SHADOW_ROOM)
      .position({ x: -GLASS_SHADOW_ROOM, y: -GLASS_SHADOW_ROOM })
      .onChange((index: number) => {
        if (index !== this.params.index) this.params.onPick(index);
      })
    }
    .width(BAR_W)
    .height(BAR_H)
    .clip(false)
  }
}

// A segment: a symbol beside its label, the picked one in the selected ink
// (as the root tab bar). A floating HdsTabs bar draws bottom-style tabs
// only: SubTabBarStyle labels did not show on it (tablet emulator).
function segment(icon: Resource, label: Resource): BottomTabBarStyle {
  return BottomTabBarStyle.of({
    normal: new SymbolGlyphModifier(icon).fontColor([$r('sys.color.font_secondary')]),
    selected: new SymbolGlyphModifier(icon).fontColor([$r('app.color.nav_selected')])
  }, label)
    .layoutMode(LayoutMode.HORIZONTAL)
    .labelStyle({
      selectedColor: $r('app.color.nav_selected'),
      unselectedColor: $r('sys.color.font_secondary'),
      font: { size: 14, weight: FontWeight.Medium }
    })
    .iconStyle({ selectedColor: $r('app.color.nav_selected'), unselectedColor: $r('sys.color.font_secondary') })
    .padding({ left: 8, right: 8 });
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
