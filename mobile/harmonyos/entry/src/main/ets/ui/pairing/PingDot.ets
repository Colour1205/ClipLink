import { curves } from '@kit.ArkUI';
import { REDUCE_MOTION_KEY } from '../Motion';

const DOT_VP: number = 8;
const RING_VP: number = 12;
const PING_MS: number = 1800;

// The green dot beside "Nearby": a ring grows out of it and fades, over and
// over, while the list is on screen. One property animation on the render
// thread, set going once; with reduce motion there is no ring.
@Component
export struct PingDot {
  @StorageProp(REDUCE_MOTION_KEY) @Watch('onReduceMotion') reduceMotion: boolean = false;
  @State private pinging: boolean = false;
  private shown: boolean = false;

  // The setting can change while the screen is open: stop the ring, or start
  // it on the ring the change has just put back.
  private onReduceMotion(): void {
    if (!this.shown) return;
    if (this.reduceMotion) {
      this.stop();
    } else {
      // After the frame that builds the ring, so it animates from its start.
      setTimeout(() => {
        if (this.shown) this.start();
      }, 0);
    }
  }

  private start(): void {
    if (this.reduceMotion) return;
    this.getUIContext().animateTo({
      duration: PING_MS,
      curve: curves.cubicBezierCurve(0.2, 0.7, 0.3, 1),
      iterations: -1,
    }, () => {
      this.pinging = true;
    });
  }

  private stop(): void {
    this.getUIContext().animateTo({ duration: 0 }, () => {
      this.pinging = false;
    });
  }

  build() {
    Stack() {
      if (!this.reduceMotion) {
        Row()
          .width(RING_VP)
          .height(RING_VP)
          .borderRadius(RING_VP / 2)
          .backgroundColor($r('app.color.device_online'))
          .scale({ x: this.pinging ? 1.9 : 0.6, y: this.pinging ? 1.9 : 0.6 })
          .opacity(this.pinging ? 0 : 0.55)
      }
      Row()
        .width(DOT_VP)
        .height(DOT_VP)
        .borderRadius(DOT_VP / 2)
        .backgroundColor($r('app.color.device_online'))
    }
    .width(RING_VP)
    .height(RING_VP)
    .onAppear(() => {
      this.shown = true;
      this.start();
    })
    .onDisAppear(() => {
      this.shown = false;
      this.stop();
    })
  }
}
