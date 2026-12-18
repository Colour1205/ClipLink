import { GlassPill } from './GlassPill';
import { MATERIAL_KEY, REDUCE_MOTION_KEY, SPRING_QUICK, SPRING_RELEASE, spring } from './Motion';
import { AT_REST, Deform, pressDeform } from './GlassTouch';

// The light under the finger: a white glow, brightest in the middle, as wide
// as this many times the pill's height.
const LIGHT_SPAN: number = 3.6;
const LIGHT_CORE: string = '#E6FFFFFF';
const LIGHT_MID: string = '#66FFFFFF';
const LIGHT_EDGE: string = '#00FFFFFF';
const RIM_LIT: string = '#59FFFFFF';
const LIGHT_FADE_MS: number = 180;

// A pill of liquid glass that answers a finger as the system's glass does:
// a light follows the finger across it, the rim brightens, and the pill grows
// on a press and squashes and stretches as the finger drags, springing back
// on release. It is sized by its content, which goes on top.
//
// stretch off keeps the press but not the drag, for a
// pill whose drag moves something inside it (the pairing switch's thumb).
// Without material support the pill is a solid surface with a soft shadow.
//
// The light sits between the glass and the content, so a security component
// on top (Paste) is never covered. Not for a system control that opens a popup
// (the Select): wrapped in one, it opened once and then took no more taps.
@Component
export struct GlassSurface {
  @StorageProp(MATERIAL_KEY) material: boolean = false;
  @StorageProp(REDUCE_MOTION_KEY) reduceMotion: boolean = false;
  stretch: boolean = true;
  solidShadow: boolean = true;
  // On: a drag that starts on the pill is the pill's, even where the touch
  // also reaches a list under it (the Paste dock lets touches through round
  // its pill).
  holdsDrag: boolean = false;
  // Corner radius; a capsule (half the height) when not set.
  radius: number = -1;
  @BuilderParam content: () => void;
  @State private pillWidth: number = 0;
  @State private pillHeight: number = 0;
  @State private pressed: boolean = false;
  @State private lightX: number = 0;
  @State private lightY: number = 0;
  @State private deform: Deform = AT_REST;
  private downX: number = 0;
  private downY: number = 0;

  private corner(): number {
    return this.radius >= 0 ? this.radius : this.pillHeight / 2;
  }

  private glassShown(): boolean {
    return this.material && this.pillWidth > 0;
  }

  private shapeTo(next: Deform, curve: ICurve): void {
    if (this.reduceMotion) return;
    this.getUIContext().animateTo(spring(false, curve), () => {
      this.deform = next;
    });
  }

  private onFinger(event: TouchEvent): void {
    const touch: TouchObject | undefined = event.changedTouches[0];
    if (touch === undefined) return;
    switch (event.type) {
      case TouchType.Down:
        this.downX = touch.x;
        this.downY = touch.y;
        this.lightX = touch.x;
        this.lightY = touch.y;
        this.pressed = true;
        this.shapeTo(pressDeform(0, 0, this.stretch), SPRING_QUICK);
        break;
      case TouchType.Move:
        this.lightX = touch.x;
        this.lightY = touch.y;
        this.shapeTo(pressDeform(touch.x - this.downX, touch.y - this.downY, this.stretch), SPRING_QUICK);
        break;
      case TouchType.Up:
      case TouchType.Cancel:
        this.pressed = false;
        this.shapeTo(AT_REST, SPRING_RELEASE);
        break;
      default:
        break;
    }
  }

  build() {
    Stack() {
      if (this.glassShown()) {
        GlassPill({ pillWidth: this.pillWidth, pillHeight: this.pillHeight })
      }
      this.light()
      this.content()
    }
    .borderRadius(this.corner())
    .backgroundColor(this.glassShown() ? Color.Transparent : $r('sys.color.comp_background_primary'))
    .shadow(this.glassShown() || !this.solidShadow ? { radius: 0 } : ShadowStyle.OUTER_DEFAULT_SM)
    .clip(false)
    .scale({ x: this.deform.scaleX, y: this.deform.scaleY })
    .translate({ x: this.deform.x, y: this.deform.y })
    .onAreaChange((_old: Area, area: Area) => {
      const w: number = Math.round(Number(area.width));
      const h: number = Math.round(Number(area.height));
      if (w !== this.pillWidth) this.pillWidth = w;
      if (h !== this.pillHeight) this.pillHeight = h;
    })
    .onTouch((event: TouchEvent) => {
      this.onFinger(event);
    })
    .gesture(PanGesture({ distance: 1 }))
    // The drag above only for a pill that holds drags; any other pill lets
    // them go (the device chips scroll sideways in their row).
    .onGestureJudgeBegin(() => this.holdsDrag ? GestureJudgeResult.CONTINUE : GestureJudgeResult.REJECT)
  }

  @Builder
  light() {
    Stack() {
      Column()
        .width(this.pillHeight * LIGHT_SPAN)
        .height(this.pillHeight * LIGHT_SPAN)
        .position({
          x: this.lightX - this.pillHeight * LIGHT_SPAN / 2,
          y: this.lightY - this.pillHeight * LIGHT_SPAN / 2
        })
        .radialGradient({
          center: [this.pillHeight * LIGHT_SPAN / 2, this.pillHeight * LIGHT_SPAN / 2],
          radius: this.pillHeight * LIGHT_SPAN / 2,
          colors: [[LIGHT_CORE, 0], [LIGHT_MID, 0.45], [LIGHT_EDGE, 1]]
        })
    }
    .width(this.pillWidth)
    .height(this.pillHeight)
    .borderRadius(this.corner())
    .border({ width: 1, color: RIM_LIT, radius: this.corner() })
    .clip(true)
    .opacity(this.pressed ? 1 : 0)
    .animation({ duration: LIGHT_FADE_MS, curve: Curve.EaseOut })
    .hitTestBehavior(HitTestMode.None)
    .accessibilityLevel('no')
  }
}
