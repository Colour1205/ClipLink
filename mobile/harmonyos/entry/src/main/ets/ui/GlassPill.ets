import { hdsMaterial, HdsTabs, HdsTabsFloatingStyle } from '@kit.UIDesignKit';
import { COLOR_MODE_KEY, MATERIAL_KEY } from './Motion';

// The floating style that turns an HdsTabs bar into a piece of liquid glass
// (Huawei Themes' trick, as in AnyWallet): the system renders material on an
// HdsTabs floating bar anywhere, never on a page's own Row. `width` is the bar
// width in vp; the bar is lifted `bottomMargin` into the middle of the HdsTabs
// (see GLASS_SHADOW_ROOM). Without material support it has none and the caller
// draws a solid fill.
export function glassTabsStyle(material: boolean, width: number, bottomMargin: number = 0): HdsTabsFloatingStyle {
  const w: number = Math.max(0, width);
  return {
    barWidth: { smallWidth: w, mediumWidth: w, largeWidth: w },
    barSideMargin: 0,
    barBottomMargin: Math.max(0, bottomMargin),
    gradientMask: { maskColor: Color.Transparent, maskHeight: 0 },
    lightColor: Color.White,
    barOpacity: 1,
    systemMaterialEffect: {
      materialType: material ? hdsMaterial.MaterialType.ADAPTIVE : hdsMaterial.MaterialType.NONE,
      materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE
    }
  };
}

// Room around the glass for the material's own shadow and rim light. HdsTabs
// clips what it draws to its bounds, so one sized exactly to the pill cut the
// shadow into a hard grey rectangle (AnyWallet, SGT-AL10); 12 vp was not enough.
export const GLASS_SHADOW_ROOM: number = 28;

// A plain liquid-glass capsule: a single-tab HdsTabs whose floating bar is the
// glass. It draws nothing else and takes no touches; the caller stacks its own
// content on top. Give it the measured size of that content, never '100%'
// (inside a sideways Scroll that stretched it across the row), and draw it
// only when the material is on and the width is known.
//
// The material is picked when the bar is made and does not follow a light/dark
// switch (a pill in a title bar slot stayed light in dark mode, updateConfiguration
// or not), so the bar is made again for each colour mode.
@Component
export struct GlassPill {
  @StorageProp(MATERIAL_KEY) material: boolean = false;
  @StorageProp(COLOR_MODE_KEY) colorMode: number = -1;
  @Prop pillWidth: number = 0;
  @Prop pillHeight: number = 40;

  build() {
    Stack() {
      ForEach([this.colorMode], () => {
        this.bar()
      }, (mode: number) => `${mode}`)
    }
    .width(this.pillWidth)
    .height(this.pillHeight)
    .clip(false)
    .hitTestBehavior(HitTestMode.None)
    .accessibilityLevel('no')
  }

  @Builder
  bar() {
    HdsTabs({ barPosition: BarPosition.End, index: 0 }) {
      TabContent() {
      }
      .tabBar(SubTabBarStyle.of('')
        .indicator({ color: Color.Transparent, height: 0 })
        .padding(0))
    }
    .scrollable(false)
    .barOverlap(true)
    .barHeight(this.pillHeight)
    .barFloatingStyle(glassTabsStyle(this.material, this.pillWidth, GLASS_SHADOW_ROOM))
    .width(this.pillWidth + 2 * GLASS_SHADOW_ROOM)
    .height(this.pillHeight + 2 * GLASS_SHADOW_ROOM)
    .position({ x: -GLASS_SHADOW_ROOM, y: -GLASS_SHADOW_ROOM })
    .hitTestBehavior(HitTestMode.None)
  }
}
