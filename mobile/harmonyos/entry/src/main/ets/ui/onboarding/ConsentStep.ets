import { tapHaptic } from '../Haptics';
import { REDUCE_MOTION_KEY } from '../Motion';
import {
  enterAnimation, enterOffset, ONB_CARD_RADIUS, onbDivider, onbFillButton, onbRowLead, onbTintButton, onbTitle
} from './OnboardingParts';

interface ConsentPoint {
  icon: Resource;
  text: Resource;
}

const POINTS: ConsentPoint[] = [
  { icon: $r('app.media.ic_onb_lock'), text: $r('app.string.onb_privacy_direct') },
  { icon: $r('app.media.ic_onb_noaccount'), text: $r('app.string.onb_privacy_noaccount') },
  { icon: $r('app.media.ic_onb_clipboard'), text: $r('app.string.onb_privacy_clipboard') },
];

// Step 2: what ClipLink does with your data, the policy, and Agree or
// Disagree. Nothing is read or asked for before Agree.
@Component
export struct ConsentStep {
  @StorageProp(REDUCE_MOTION_KEY) reduceMotion: boolean = false;
  @Prop accent: ResourceColor = Color.Blue;
  onPolicy: () => void = () => {};
  onAgree: () => void = () => {};
  onDisagree: () => void = () => {};
  @State private shown: boolean = false;

  build() {
    Column() {
      Column() {
        onbTitle($r('app.string.onb_privacy'))
      }
      .opacity(this.shown ? 1 : 0).translate(enterOffset(this.shown))
      .animation(enterAnimation(0, this.reduceMotion))
      Column() {
        ForEach(POINTS, (point: ConsentPoint) => {
          Row({ space: 14 }) {
            onbRowLead(point.icon, point.text, '')
          }.width('100%').padding({ left: 16, right: 16, top: 13, bottom: 13 })
          onbDivider()
        }, (point: ConsentPoint, index: number) => `${index}`)
        Row({ space: 14 }) {
          onbRowLead($r('app.media.ic_onb_doc'), $r('app.string.onb_policy'), '')
          Image($r('app.media.ic_chevron_right')).width(16).height(16)
        }
        .width('100%').constraintSize({ minHeight: 56 })
        .padding({ left: 16, right: 12, top: 13, bottom: 13 })
        .clickEffect({ level: ClickEffectLevel.MIDDLE })
        .onClick(() => { tapHaptic(); this.onPolicy(); })
      }
      .width('100%').margin({ top: 18 })
      .backgroundColor($r('app.color.onb_card')).borderRadius(ONB_CARD_RADIUS).clip(true)
      .opacity(this.shown ? 1 : 0).translate(enterOffset(this.shown))
      .animation(enterAnimation(1, this.reduceMotion))
      Text($r('app.string.onb_fine')).fontSize(12).lineHeight(17).fontColor($r('app.color.onb_ink2'))
        .textAlign(TextAlign.Center).width('100%').margin({ top: 12 })
        .opacity(this.shown ? 1 : 0).translate(enterOffset(this.shown))
        .animation(enterAnimation(2, this.reduceMotion))
      Row({ space: 12 }) {
        onbTintButton($r('app.string.onb_disagree'), $r('sys.symbol.xmark'), () => { this.onDisagree(); })
        onbFillButton($r('app.string.onb_agree'), this.accent, $r('sys.symbol.checkmark'), false, () => { this.onAgree(); })
      }
      .width('100%').margin({ top: 18 })
      .opacity(this.shown ? 1 : 0).translate(enterOffset(this.shown))
      .animation(enterAnimation(3, this.reduceMotion))
    }
    .width('100%')
    .onAppear(() => { this.shown = true; })
  }
}
