import { curves } from '@kit.ArkUI';

// One ring of the Nearby wave: a disc the size of the centre mark that grows
// outward and fades once per cycle. It waits `offsetMs` into the cycle, runs
// for `ringMs`, then stays hidden until the cycle ends, so the parent can
// group rings into bursts with a pause between them. A keyframe animation on
// the render thread; the parent builds it only while the wave should run.
@Component
export struct RippleRing {
  @Prop diameter: number = 72;
  @Prop color: ResourceColor = $r('sys.color.brand');
  @Prop offsetMs: number = 0;
  @Prop ringMs: number = 1800;
  @Prop cycleMs: number = 3800;
  @Prop maxScale: number = 2.4;
  // Stronger in dark mode, where a faint accent vanishes into the black.
  @Prop startOpacity: number | Resource = $r('app.float.nearby_wave_opacity');
  @State private ringScale: number = 1;
  @State private ringOpacity: number = 0;

  private peakOpacity(): number {
    if (typeof this.startOpacity === 'number') {
      return this.startOpacity;
    }
    return this.getUIContext().getHostContext()!.resourceManager.getNumber(this.startOpacity);
  }

  private start(): void {
    const peak: number = this.peakOpacity();
    const appearMs: number = 1;
    const holdMs: number = Math.max(0, this.cycleMs - this.offsetMs - appearMs - this.ringMs);
    this.getUIContext().keyframeAnimateTo({ iterations: -1 }, [
      // Hidden: shrink back while invisible, then wait for this ring's turn.
      { duration: this.offsetMs, event: () => {
        this.ringScale = 1;
        this.ringOpacity = 0;
      } },
      { duration: appearMs, event: () => {
        this.ringOpacity = peak;
      } },
      { duration: this.ringMs, curve: curves.cubicBezierCurve(0.25, 0.5, 0.5, 1), event: () => {
        this.ringScale = this.maxScale;
        this.ringOpacity = 0;
      } },
      // The rest of the cycle: the pause after the burst.
      { duration: holdMs, event: () => {
        this.ringScale = this.maxScale;
      } },
    ]);
  }

  private stop(): void {
    this.getUIContext().animateTo({ duration: 0 }, () => {
      this.ringScale = 1;
      this.ringOpacity = 0;
    });
  }

  build() {
    Row()
      .width(this.diameter)
      .height(this.diameter)
      .borderRadius(this.diameter / 2)
      .backgroundColor(this.color)
      .scale({ x: this.ringScale, y: this.ringScale })
      .opacity(this.ringOpacity)
      .hitTestBehavior(HitTestMode.None)
      .onAppear(() => {
        this.start();
      })
      .onDisAppear(() => {
        this.stop();
      })
  }
}
