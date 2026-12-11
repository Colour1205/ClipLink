import { REDUCE_MOTION_KEY } from '../Motion';
import { enterAnimation, enterOffset, onbFillButton, SPRING_POP } from './OnboardingParts';

const DEVICE_ICONS: Resource[] = [
  $r('app.media.ic_onb_phone'), $r('app.media.ic_onb_tablet'),
  $r('app.media.ic_onb_laptop'), $r('app.media.ic_onb_desktop'),
];

// Step 1: the icon, the name, what it does, and the kinds of device it links.
@Component
export struct WelcomeStep {
  @StorageProp(REDUCE_MOTION_KEY) reduceMotion: boolean = false;
  @Prop accent: ResourceColor = Color.Blue;
  onStart: () => void = () => {};
  @State private shown: boolean = false;

  private popIn(index: number): AnimateParam {
    if (this.reduceMotion) return { duration: 0 };
    return { curve: SPRING_POP, delay: 240 + index * 80 };
  }

  build() {
    Column() {
      Image($r('app.media.startIcon'))
        .width(84).height(84).borderRadius(22)
        .shadow({ radius: 28, color: '#383C2814', offsetY: 10 })
        .scale({ x: this.shown ? 1 : 0.7, y: this.shown ? 1 : 0.7 })
        .opacity(this.shown ? 1 : 0)
        .animation(enterAnimation(0, this.reduceMotion))
      Text('ClipLink').fontSize(28).fontWeight(FontWeight.Bold).fontColor($r('app.color.onb_ink'))
        .margin({ top: 18 })
        .opacity(this.shown ? 1 : 0).translate(enterOffset(this.shown))
        .animation(enterAnimation(1, this.reduceMotion))
      Text($r('app.string.onb_tagline')).fontSize(15).fontColor($r('app.color.onb_ink2'))
        .textAlign(TextAlign.Center).margin({ top: 6 })
        .opacity(this.shown ? 1 : 0).translate(enterOffset(this.shown))
        .animation(enterAnimation(2, this.reduceMotion))
      Row({ space: 20 }) {
        ForEach(DEVICE_ICONS, (icon: Resource, index: number) => {
          Image(icon).width(30).height(30)
            .scale({ x: this.shown ? 1 : 0.6, y: this.shown ? 1 : 0.6 })
            .translate(enterOffset(this.shown))
            .opacity(this.shown ? 1 : 0)
            .animation(this.popIn(index))
        }, (icon: Resource, index: number) => `${index}`)
      }
      .margin({ top: 22 })
      Row() {
        onbFillButton($r('app.string.onb_start'), this.accent, $r('sys.symbol.arrow_right'), true, () => { this.onStart(); })
      }
      .width('100%').margin({ top: 22 })
      .opacity(this.shown ? 1 : 0).translate(enterOffset(this.shown))
      .animation(enterAnimation(4, this.reduceMotion))
    }
    .width('100%')
    .padding({ top: 6, bottom: 4 })
    .alignItems(HorizontalAlign.Center)
    .onAppear(() => { this.shown = true; })
  }
}
