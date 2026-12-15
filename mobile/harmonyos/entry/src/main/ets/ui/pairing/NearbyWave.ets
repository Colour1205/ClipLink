import { REDUCE_MOTION_KEY } from '../Motion';
import { RippleRing } from './RippleRing';

// A burst of three rings close together, then a pause, like a ping.
const RINGS: number[] = [0, 1, 2];
const RING_MS: number = 1800;
const RING_GAP_MS: number = 300;
const PAUSE_MS: number = 1400;
const CYCLE_MS: number = RING_GAP_MS * (RINGS.length - 1) + RING_MS + PAUSE_MS;

// The empty Nearby view's mark: the devices glyph on a soft disc with rings
// radiating out of it in bursts while it looks for devices. The rings run only while
// the mark is on screen and never with reduce motion; they scale on the
// render thread, so they move nothing around them.
@Component
export struct NearbyWave {
  @StorageProp(REDUCE_MOTION_KEY) reduceMotion: boolean = false;
  @Prop accent: ResourceColor = $r('sys.color.brand');
  @Prop tint: ResourceColor = $r('sys.color.comp_background_tertiary');
  @Prop diameter: number = 72;
  @State private onScreen: boolean = false;

  build() {
    Stack() {
      if (this.onScreen && !this.reduceMotion) {
        ForEach(RINGS, (ring: number) => {
          RippleRing({
            diameter: this.diameter,
            color: this.accent,
            offsetMs: ring * RING_GAP_MS,
            ringMs: RING_MS,
            cycleMs: CYCLE_MS,
          })
        }, (ring: number) => `${ring}`)
      }
      // An opaque base, so the rings do not show through the see-through tint.
      Row()
        .width(this.diameter)
        .height(this.diameter)
        .borderRadius(this.diameter / 2)
        .backgroundColor($r('sys.color.background_secondary'))
      Stack() {
        Image($r('app.media.ic_empty_devices'))
          .width(this.diameter * 0.47)
          .height(this.diameter * 0.47)
      }
      .width(this.diameter)
      .height(this.diameter)
      .borderRadius(this.diameter / 2)
      .backgroundColor(this.tint)
    }
    .width(this.diameter)
    .height(this.diameter)
    .clip(false)
    .onVisibleAreaChange([0, 1], (isExpanding: boolean, ratio: number) => {
      this.onScreen = ratio > 0;
    })
  }
}
