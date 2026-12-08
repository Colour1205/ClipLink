import { ComponentContent } from '@kit.ArkUI';
import {
  BlurStrategy, BottomBuilderParams, BottomBuilderShowType, HdsNavigationTitleBarOptions, HdsNavigationTitleBarStyle
} from '@kit.UIDesignKit';

// Custom content for the HDS title bar's bottom slot (AnyWallet's pattern).
// HDS builds slot content from native code: a plain or global @Builder crashed
// and a bound one drew nothing, so it gets a ComponentContent made from a
// wrapped global builder. Keep one per title bar in a plain field (never
// @State: a state proxy would reach HDS instead of the node), let the content
// follow state through the @Observed object it is given, and dispose of it
// when the page goes.
//
// The bar gets the same BottomBuilderParams object on every rebuild, so a
// rebuild never looks like a new slot to HDS: the node is not detached and
// attached again, and the chips' sideways scroll survives.
export class TitleBarSlot<T extends Object> {
  readonly content: ComponentContent<T>;
  readonly height: number;
  readonly bottom: BottomBuilderParams;

  constructor(uiContext: UIContext, builder: WrappedBuilder<[T]>, params: T, height: number) {
    this.content = new ComponentContent<T>(uiContext, builder, params);
    this.height = height;
    // builderComponent wins over builder (which must still be given).
    this.bottom = {
      builder: undefined,
      builderComponent: this.content,
      height: height,
      showType: BottomBuilderShowType.DIRECTLY_SHOW
    };
  }

  // Passes a light/dark switch on: a ComponentContent does not follow it by
  // itself, which would leave its resource colours in the old mode.
  updateConfiguration(): void {
    if (!this.content.isDisposed()) {
      this.content.updateConfiguration();
    }
  }

  dispose(): void {
    if (!this.content.isDisposed()) {
      this.content.dispose();
    }
  }
}

// The gradient blur's mask under a bar with a bottom slot: HDS counts the slot
// in the bar's height and adds this, so the blur ends at the bar's bottom edge
// instead of 32 vp lower over the first cards (1, not 0: HDS reads 0 as the
// default). A low radius keeps the fade gentle; the glass is in the pills.
const SLOT_MASK_EXTRA: number = 1;
const SLOT_BLUR_RADIUS: number = 16;

// Title bar options with a bottom slot pinned under the title. The blur is
// forced on (ADAPTIVE may drop it by system policy) so rows behind the slot
// stay soft.
export function withBottomSlot(options: HdsNavigationTitleBarOptions, bottom: BottomBuilderParams): HdsNavigationTitleBarOptions {
  const slotStyle: HdsNavigationTitleBarStyle = {
    backgroundStyle: { maskExtraHeight: SLOT_MASK_EXTRA, blurRadius: SLOT_BLUR_RADIUS }
  };
  if (options.style !== undefined) {
    options.style.originalStyle = slotStyle;
    options.style.scrollEffectStyle = slotStyle;
    options.style.blurStrategy = BlurStrategy.ENABLE;
  }
  if (options.content !== undefined) {
    options.content.bottomBuilder = bottom;
  }
  return options;
}
