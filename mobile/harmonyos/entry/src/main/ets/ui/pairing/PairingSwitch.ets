import { GlassSurface } from '../GlassSurface';
import { tapHaptic } from '../Haptics';
import { AT_REST, Deform, nearestSegment, thumbStretch, thumbUnderFinger } from '../GlassTouch';
import { MATERIAL_KEY, REDUCE_MOTION_KEY, SPRING_QUICK, SPRING_RELEASE, spring } from '../Motion';

// The pairing page's two views, by their place in the switch.
export const PAIRING_NEARBY: number = 0;
export const PAIRING_THIS_DEVICE: number = 1;

const SEGMENT_W: number = 144;
const BAR_H: number = 44;
// The picked item's capsule sits this far inside the bar.
const INSET: number = 4;
const BAR_W: number = 2 * SEGMENT_W + 2 * INSET;
const KNOB_H: number = BAR_H - 2 * INSET;
const LABEL_FP: number = 16;
const SYMBOL_FP: number = 18;
// The thumb's resting places, at the two ends.
const FIRST_LEFT: number = INSET;
const LAST_LEFT: number = INSET + SEGMENT_W;
// While a finger drags it the thumb thins out, so the light under the finger
// shows through it as it does on the system's switches.
const DRAGGED_THUMB_OPACITY: number = 0.45;

export const PAIRING_SWITCH_HEIGHT: number = BAR_H;

// What the slot follows: the view shown, the page's accent, and what a pick does.
@Observed
export class PairingSwitchParams {
  index: number = PAIRING_NEARBY;
  accent: ResourceColor = $r('sys.color.brand');
  onPick: (index: number) => void = () => {
  };
}

class Segment {
  readonly symbol: Resource;
  readonly label: Resource;

  constructor(symbol: Resource, label: Resource) {
    this.symbol = symbol;
    this.label = label;
  }
}

const SEGMENTS: Segment[] = [
  new Segment($r('sys.symbol.dot_radiowaves_left_and_right'), $r('app.string.pairing_nearby')),
  new Segment($r('sys.symbol.qrcode'), $r('app.string.pairing_this_device')),
];

// "Nearby" | "This device" under the pairing page's title, drawn as Notes
// draws its switch: a capsule of glass (solid where the device has no
// material), the picked item on an inner grey capsule, its symbol and label in
// the accent. A tap picks a side; a drag carries the thumb under the finger,
// stretched by its speed, and on release it springs to the nearer side. The
// system segmented controls (SegmentButtonV2) stack a symbol over its label,
// so this one is drawn here to keep them side by side.
@Component
export struct PairingSwitch {
  @ObjectLink params: PairingSwitchParams;
  @StorageProp(MATERIAL_KEY) material: boolean = false;
  @StorageProp(REDUCE_MOTION_KEY) reduceMotion: boolean = false;
  // Taken from the page once; after that the switch keeps its own pick.
  @State private picked: number = PAIRING_NEARBY;
  // The thumb's left edge; under a finger while one drags it.
  @State private thumbLeft: number = FIRST_LEFT;
  @State private dragging: boolean = false;
  @State private thumbShape: Deform = AT_REST;

  aboutToAppear(): void {
    this.picked = this.params.index;
    this.thumbLeft = this.restingLeft(this.picked);
  }

  private restingLeft(index: number): number {
    return FIRST_LEFT + index * SEGMENT_W;
  }

  private pick(index: number): void {
    const changed: boolean = index !== this.picked;
    this.getUIContext().animateTo(spring(this.reduceMotion, SPRING_RELEASE), () => {
      this.picked = index;
      this.thumbLeft = this.restingLeft(index);
      this.thumbShape = AT_REST;
    });
    if (changed) {
      this.params.onPick(index);
    }
  }

  // Ticks the moment the thumb crosses onto the other side, before anything
  // is drawn, so the tick lands with the finger rather than after it.
  private follow(x: number, velocity: number): void {
    const left: number = thumbUnderFinger(x, SEGMENT_W, FIRST_LEFT, LAST_LEFT);
    const over: number = nearestSegment(left, FIRST_LEFT, SEGMENT_W, SEGMENTS.length);
    if (over !== this.lit()) {
      tapHaptic();
    }
    this.getUIContext().animateTo(spring(this.reduceMotion, SPRING_QUICK), () => {
      this.thumbLeft = left;
      this.thumbShape = this.reduceMotion ? AT_REST : thumbStretch(velocity);
    });
  }

  // The side the labels light up for: under the thumb while it is dragged.
  private lit(): number {
    return this.dragging ? nearestSegment(this.thumbLeft, FIRST_LEFT, SEGMENT_W, SEGMENTS.length) : this.picked;
  }

  build() {
    Stack() {
      GlassSurface({ stretch: false, solidShadow: true }) {
        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width(SEGMENT_W)
            .height(KNOB_H)
            .borderRadius(KNOB_H / 2)
            .backgroundColor($r('sys.color.comp_background_tertiary'))
            .opacity(this.dragging ? DRAGGED_THUMB_OPACITY : 1)
            .scale({ x: this.thumbShape.scaleX, y: this.thumbShape.scaleY })
            .translate({ x: this.thumbLeft })
          Row() {
            ForEach(SEGMENTS, (segment: Segment, index: number) => {
              this.item(segment, index)
            }, (segment: Segment, index: number) => `${index}`)
          }
          .padding({ left: INSET, right: INSET })
        }
        .width(BAR_W)
        .height(BAR_H)
        // The glass brings its own rim; the solid capsule gets a hairline.
        .border(this.material ? { width: 0 } : { width: 0.5, color: $r('sys.color.comp_divider'), radius: BAR_H / 2 })
        .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 4 })
          .onActionStart((event: GestureEvent) => {
            this.dragging = true;
            this.follow(event.fingerList[0]?.localX ?? this.thumbLeft + SEGMENT_W / 2, event.velocityX);
          })
          .onActionUpdate((event: GestureEvent) => {
            this.follow(event.fingerList[0]?.localX ?? this.thumbLeft + SEGMENT_W / 2, event.velocityX);
          })
          .onActionEnd(() => {
            this.dragging = false;
            this.pick(nearestSegment(this.thumbLeft, FIRST_LEFT, SEGMENT_W, SEGMENTS.length));
          })
          .onActionCancel(() => {
            this.dragging = false;
            this.pick(this.picked);
          }))
      }
    }
  }

  @Builder
  item(segment: Segment, index: number) {
    Row({ space: 6 }) {
      SymbolGlyph(segment.symbol)
        .fontSize(SYMBOL_FP)
        .fontColor([this.ink(index)])
      Text(segment.label)
        .fontSize(LABEL_FP)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.ink(index))
        .maxFontScale(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width(SEGMENT_W)
    .height(KNOB_H)
    .justifyContent(FlexAlign.Center)
    .accessibilityGroup(true)
    .accessibilitySelected(index === this.picked)
    .onClick(() => {
      if (index === this.picked) return;
      tapHaptic();
      this.pick(index);
    })
  }

  private ink(index: number): ResourceColor {
    return index === this.lit() ? this.params.accent : $r('sys.color.font_secondary');
  }
}
