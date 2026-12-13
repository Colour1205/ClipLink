import { curves, LengthMetrics } from '@kit.ArkUI';
import uiMaterial from '@ohos.arkui.uiMaterial';
import { REDUCE_MOTION_KEY } from '../Motion';
import { ConsentStep } from './ConsentStep';
import { ONB_PADDING_H } from './OnboardingParts';
import { PermissionsStep } from './PermissionsStep';
import { WelcomeStep } from './WelcomeStep';

export const ONB_WELCOME: number = 0;
export const ONB_CONSENT: number = 1;
export const ONB_PERMISSIONS: number = 2;
const STEP_COUNT: number = 3;
const SHEET_RADIUS_VP: number = 34;
const CENTER_WIDTH_VP: number = 420;
const STEP_EASE: ICurve = curves.cubicBezierCurve(0.3, 0.7, 0.2, 1);

// The first-launch sheet's options, as AnyWallet's glass sheets: no system
// title, close or drag bar, the app's mask, and the floating material where
// the device has it. At the bottom on a phone, in the middle on anything
// wider. The caller decides whether it may close (see onWillDismiss).
export function onboardingSheetOptions(material: boolean, wide: boolean,
  onWillDismiss: (action: DismissSheetAction) => void): SheetOptions {
  const options: SheetOptions = {
    height: SheetSize.FIT_CONTENT,
    preferType: wide ? SheetType.CENTER : SheetType.BOTTOM,
    width: wide ? CENTER_WIDTH_VP : undefined,
    showClose: false,
    dragBar: false,
    maskColor: $r('app.color.onb_mask'),
    radius: LengthMetrics.vp(SHEET_RADIUS_VP),
    backgroundColor: material ? Color.Transparent : $r('app.color.onb_sheet'),
    systemMaterial: material ? new uiMaterial.ImmersiveMaterial({
      style: uiMaterial.ImmersiveStyle.REGULAR,
      materialColor: $r('app.color.onb_sheet_tint'),
      colorInvert: true
    }) : undefined,
    onWillDismiss: onWillDismiss,
  };
  return options;
}

// Welcome, then the privacy consent, then the permissions: one sheet whose
// steps slide across, with the dots at the top following along. All the work
// (opening the website, saving the consent, asking for permissions, closing)
// is the caller's.
@Component
export struct OnboardingSheet {
  @StorageProp(REDUCE_MOTION_KEY) reduceMotion: boolean = false;
  @Link step: number;
  @Prop accent: ResourceColor = Color.Blue;
  @Prop accentTint: ResourceColor = Color.Gray;
  @Prop clipboardAllowed: boolean = false;
  @Prop notifyAllowed: boolean = false;
  @Prop bluetoothAllowed: boolean = false;
  onWebsite: () => void = () => {};
  onPolicy: () => void = () => {};
  onAgree: () => void = () => {};
  onDisagree: () => void = () => {};
  onAllowClipboard: () => void = () => {};
  onAllowNotify: () => void = () => {};
  onAllowBluetooth: () => void = () => {};
  onDone: () => void = () => {};

  // A new step comes in from the right while the old one leaves to the left.
  private stepEffect(): TransitionEffect {
    if (this.reduceMotion) return TransitionEffect.IDENTITY;
    return TransitionEffect.asymmetric(
      TransitionEffect.translate({ x: 140 }).combine(TransitionEffect.opacity(0)),
      TransitionEffect.translate({ x: -140 }).combine(TransitionEffect.opacity(0))
    ).animation({ duration: 450, curve: STEP_EASE });
  }

  private dotAnimation(): AnimateParam {
    return this.reduceMotion ? { duration: 0 } : { curve: curves.springMotion(0.4, 0.75) };
  }

  @Builder
  dots() {
    Row({ space: 6 }) {
      ForEach([0, 1, 2], (index: number) => {
        Row()
          .width(index === this.step ? 18 : 6).height(6).borderRadius(3)
          .backgroundColor(index === this.step ? this.accent : $r('app.color.onb_dot'))
          .animation(this.dotAnimation())
      }, (index: number) => `${index}`)
    }
    .accessibilityText(`${this.step + 1}/${STEP_COUNT}`)
  }

  build() {
    Column() {
      this.dots()
      Stack({ alignContent: Alignment.Top }) {
        if (this.step === ONB_WELCOME) {
          WelcomeStep({
            accent: this.accent,
            onNext: () => { this.step = ONB_CONSENT; },
            onWebsite: () => { this.onWebsite(); },
          })
            .transition(this.stepEffect())
        } else if (this.step === ONB_CONSENT) {
          ConsentStep({
            accent: this.accent,
            onPolicy: () => { this.onPolicy(); },
            onAgree: () => { this.onAgree(); },
            onDisagree: () => { this.onDisagree(); },
          })
            .transition(this.stepEffect())
        } else {
          PermissionsStep({
            accent: this.accent,
            accentTint: this.accentTint,
            clipboardAllowed: this.clipboardAllowed,
            notifyAllowed: this.notifyAllowed,
            bluetoothAllowed: this.bluetoothAllowed,
            onAllowClipboard: () => { this.onAllowClipboard(); },
            onAllowNotify: () => { this.onAllowNotify(); },
            onAllowBluetooth: () => { this.onAllowBluetooth(); },
            onDone: () => { this.onDone(); },
          })
            .transition(this.stepEffect())
        }
      }
      .width('100%')
      .margin({ top: 18 })
    }
    .width('100%')
    .padding({ left: ONB_PADDING_H, right: ONB_PADDING_H, top: 14, bottom: 22 })
    .clip(true)
  }
}
