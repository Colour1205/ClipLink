import { SymbolGlyphModifier } from '@kit.ArkUI';
import uiMaterial from '@ohos.arkui.uiMaterial';
import { DEVICES_TAB, ME_TAB } from '../synced/RootTabs';

// The root tabs, by their Tabs index, as a sidebar row or a tab-bar tab shows
// them: the label, and a system symbol (filled when selected).
export function rootTabLabel(index: number): Resource {
  if (index === DEVICES_TAB) return $r('app.string.tab_devices');
  return index === ME_TAB ? $r('app.string.tab_me') : $r('app.string.tab_synced');
}

export function rootTabSymbol(index: number, selected: boolean): Resource {
  if (index === DEVICES_TAB) return selected ? $r('sys.symbol.matebook_fill') : $r('sys.symbol.matebook');
  if (index === ME_TAB) return selected ? $r('sys.symbol.person_fill') : $r('sys.symbol.person');
  return selected ? $r('sys.symbol.rectangle_on_rectangle_fill') : $r('sys.symbol.rectangle_on_rectangle');
}

// One tab of the floating tab bar: the outline symbol over a small label,
// the filled symbol and the grayscale ink (near-black light, white dark) when
// selected. The symbols are coloured on their modifiers as well as through
// iconStyle: the tab defaults are blue literals, and iconStyle is meant for
// image icons. Both colours are resource colours, which the bar's colorInvert
// can turn over dark content.
export function rootTabBarStyle(index: number): BottomTabBarStyle {
  return BottomTabBarStyle.of({
    normal: new SymbolGlyphModifier(rootTabSymbol(index, false)).fontColor([$r('sys.color.font_secondary')]),
    selected: new SymbolGlyphModifier(rootTabSymbol(index, true)).fontColor([$r('app.color.nav_selected')])
  }, rootTabLabel(index))
    .labelStyle({
      selectedColor: $r('app.color.nav_selected'),
      unselectedColor: $r('sys.color.font_secondary'),
      font: { size: 10, weight: FontWeight.Medium }
    })
    .iconStyle({ selectedColor: $r('app.color.nav_selected'), unselectedColor: $r('sys.color.font_secondary') });
}

// The floating tab bar's glass: ultra-thin (THIN with a shadow drew a hard
// white rim around the pill), no shadow, labels and icons that invert over
// dark content, and the white light that follows the finger. Build it only
// where the device renders the material.
export function tabBarMaterial(): uiMaterial.ImmersiveMaterial {
  return new uiMaterial.ImmersiveMaterial({
    style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
    applyShadow: false,
    interactive: true,
    colorInvert: true,
    lightEffect: { color: Color.White }
  });
}
