import { tapHaptic } from '../Haptics';
import { REDUCE_MOTION_KEY } from '../Motion';
import {
  enterAnimation, enterOffset, ONB_CARD_RADIUS, onbDivider, onbFillButton, onbLead, onbRowLead, onbTitle, SPRING_POP
} from './OnboardingParts';

// A pill's state, passed as one object literal: ArkUI re-renders a @Builder
// on a change only for that form (a plain boolean argument is a copy).
interface PillState {
  allowed: boolean;
  onTap: () => void;
}

// Step 3: the three things ClipLink can ask for, each with its own Allow. All
// can be left off; Me has the same switches.
@Component
export struct PermissionsStep {
  @StorageProp(REDUCE_MOTION_KEY) reduceMotion: boolean = false;
  @Prop accent: ResourceColor = Color.Blue;
  @Prop accentTint: ResourceColor = Color.Gray;
  @Prop clipboardAllowed: boolean = false;
  @Prop notifyAllowed: boolean = false;
  @Prop bluetoothAllowed: boolean = false;
  onAllowClipboard: () => void = () => {};
  onAllowNotify: () => void = () => {};
  onAllowBluetooth: () => void = () => {};
  onDone: () => void = () => {};
  @State private shown: boolean = false;

  // Allow turns into a plain "Allowed" that pops in.
  private popEffect(): TransitionEffect {
    if (this.reduceMotion) return TransitionEffect.IDENTITY;
    return TransitionEffect.scale({ x: 0.85, y: 0.85 }).combine(TransitionEffect.opacity(0.3))
      .animation({ curve: SPRING_POP });
  }

  @Builder
  pill(state: PillState) {
    Stack() {
      if (state.allowed) {
        Text($r('app.string.onb_allowed')).fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.onb_ink2'))
          .transition(this.popEffect())
      } else {
        Button({ type: ButtonType.Capsule, stateEffect: true }) {
          Text($r('app.string.onb_allow')).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.accent)
        }
        .height(32).constraintSize({ minWidth: 64 }).padding({ left: 14, right: 14 })
        .backgroundColor(this.accentTint)
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => { tapHaptic(); state.onTap(); })
      }
    }
    .constraintSize({ minWidth: 64 })
  }

  build() {
    Column() {
      Column() {
        onbTitle($r('app.string.onb_permissions'))
        onbLead($r('app.string.onb_permissions_lead'))
      }
      .opacity(this.shown ? 1 : 0).translate(enterOffset(this.shown))
      .animation(enterAnimation(0, this.reduceMotion))
      Column() {
        Row({ space: 14 }) {
          onbRowLead($r('app.media.ic_onb_send'), $r('app.string.me_auto_capture_title'), $r('app.string.onb_clipboard_sub'))
          this.pill({ allowed: this.clipboardAllowed, onTap: () => { this.onAllowClipboard(); } })
        }
        .width('100%').constraintSize({ minHeight: 56 }).padding({ left: 16, right: 14, top: 12, bottom: 12 })
        onbDivider()
        Row({ space: 14 }) {
          onbRowLead($r('app.media.ic_onb_bell'), $r('app.string.me_notify_received_title'), $r('app.string.onb_notify_sub'))
          this.pill({ allowed: this.notifyAllowed, onTap: () => { this.onAllowNotify(); } })
        }
        .width('100%').constraintSize({ minHeight: 56 }).padding({ left: 16, right: 14, top: 12, bottom: 12 })
        onbDivider()
        Row({ space: 14 }) {
          onbRowLead($r('app.media.ic_onb_bluetooth'), $r('app.string.onb_bluetooth'), '')
          this.pill({ allowed: this.bluetoothAllowed, onTap: () => { this.onAllowBluetooth(); } })
        }
        .width('100%').constraintSize({ minHeight: 56 }).padding({ left: 16, right: 14, top: 12, bottom: 12 })
      }
      .width('100%').margin({ top: 18 })
      .backgroundColor($r('app.color.onb_card')).borderRadius(ONB_CARD_RADIUS).clip(true)
      .opacity(this.shown ? 1 : 0).translate(enterOffset(this.shown))
      .animation(enterAnimation(1, this.reduceMotion))
      Row() {
        onbFillButton($r('app.string.onb_start'), this.accent, $r('sys.symbol.checkmark'), false, () => { this.onDone(); })
      }
      .width('100%').margin({ top: 18 })
      .opacity(this.shown ? 1 : 0).translate(enterOffset(this.shown))
      .animation(enterAnimation(2, this.reduceMotion))
    }
    .width('100%')
    .onAppear(() => { this.shown = true; })
  }
}
