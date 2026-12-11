import { curves } from '@kit.ArkUI';
import { tapHaptic } from '../Haptics';

// What the first-launch sheet's steps share: the card rows, the two button
// styles and the staggered fade-up each step plays as it comes in.

export const ONB_PADDING_H: number = 20;
export const ONB_CARD_RADIUS: number = 22;
const ROW_ICON_VP: number = 22;
const BUTTON_HEIGHT_VP: number = 50;
const EASE: ICurve = curves.cubicBezierCurve(0.3, 0.7, 0.2, 1);
export const SPRING_POP: ICurve = curves.springMotion(0.42, 0.72);

// The fade-up of a step's children: child `index` starts a little after the
// one above it. With reduce motion everything is simply there.
export function enterAnimation(index: number, reduceMotion: boolean): AnimateParam {
  if (reduceMotion) return { duration: 0 };
  return { duration: 420, delay: 90 + index * 45, curve: EASE };
}

// Where a child sits before it has faded up.
export function enterOffset(shown: boolean): TranslateOptions {
  return { y: shown ? 0 : 10 };
}

// The icon and text of a card row; the caller adds what goes on the right.
@Builder
export function onbRowLead(icon: Resource, title: ResourceStr, sub: ResourceStr) {
  Image(icon).width(ROW_ICON_VP).height(ROW_ICON_VP)
  Column({ space: 2 }) {
    Text(title).fontSize(15).lineHeight(20).fontColor($r('app.color.onb_ink'))
    if (sub !== '') {
      Text(sub).fontSize(12.5).fontColor($r('app.color.onb_ink2'))
    }
  }
  .layoutWeight(1)
  .alignItems(HorizontalAlign.Start)
}

@Builder
export function onbDivider() {
  Divider().strokeWidth(1).color($r('app.color.onb_line')).margin({ left: 52 })
}

@Builder
export function onbTitle(text: ResourceStr) {
  Text(text).fontSize(26).fontWeight(FontWeight.Bold).fontColor($r('app.color.onb_ink'))
    .width('100%')
}

@Builder
export function onbLead(text: ResourceStr) {
  Text(text).fontSize(15).lineHeight(21).fontColor($r('app.color.onb_ink2'))
    .width('100%').margin({ top: 6 })
}

// The filled accent button. `symbol` sits before the label, or after it when
// `trailing` (the Next arrow points on to the next step).
@Builder
export function onbFillButton(label: ResourceStr, accent: ResourceColor, symbol: Resource | undefined,
  trailing: boolean, onTap: () => void) {
  Button({ type: ButtonType.Capsule, stateEffect: true }) {
    Row({ space: 7 }) {
      if (symbol !== undefined && !trailing) {
        SymbolGlyph(symbol).fontSize(19).fontColor([Color.White])
      }
      Text(label).fontSize(16).fontWeight(FontWeight.Medium).fontColor(Color.White)
      if (symbol !== undefined && trailing) {
        SymbolGlyph(symbol).fontSize(19).fontColor([Color.White])
      }
    }
  }
  .height(BUTTON_HEIGHT_VP)
  .layoutWeight(1)
  .backgroundColor(accent)
  .shadow({ radius: 18, color: '#29000000', offsetY: 6 })
  .clickEffect({ level: ClickEffectLevel.LIGHT })
  .onClick(() => { tapHaptic(); onTap(); })
}

// The quiet grey button (Disagree).
@Builder
export function onbTintButton(label: ResourceStr, symbol: Resource, onTap: () => void) {
  Button({ type: ButtonType.Capsule, stateEffect: true }) {
    Row({ space: 7 }) {
      SymbolGlyph(symbol).fontSize(19).fontColor([$r('app.color.onb_ink')])
      Text(label).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.onb_ink'))
    }
  }
  .height(BUTTON_HEIGHT_VP)
  .layoutWeight(1)
  .backgroundColor($r('app.color.onb_btn_tint'))
  .clickEffect({ level: ClickEffectLevel.LIGHT })
  .onClick(() => { tapHaptic(); onTap(); })
}
