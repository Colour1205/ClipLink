import { GlassPill } from './GlassPill';
import { MATERIAL_KEY, REDUCE_MOTION_KEY, spring } from './Motion';
import { DeviceChoices, onlineDotColor } from './DeviceChoices';
import { DeviceChoice, DeviceKind, choiceKey } from '../synced/DeviceChoiceModel';
import { DeviceGlyph } from './DeviceGlyph';

// The pills' sizes (AnyWallet's category pills).
export const CHIP_HEIGHT: number = 36;
const CHIP_GAP: number = 6;
const CHIP_SIDE_PADDING: number = 13;
const CHIP_ICON_SIZE: number = 15;
const CHIP_ICON_GAP: number = 5;
const CHIP_DOT: number = 6;
const ROW_GUTTER: number = 16;
const CHIP_FONT_SIZE: number = 14;

// One device pill: its own glass capsule with a small symbol, the name and,
// for another device, a dot that says whether it is online. Selected, it is a
// solid near-black pill (white on dark) with the text turned over, fading in on
// a quick spring. One font weight either way, so a pill never changes width.
// Without material support it is a solid surface with a hairline.
@Component
struct DeviceChip {
  @StorageProp(MATERIAL_KEY) material: boolean = false;
  @StorageProp(REDUCE_MOTION_KEY) reduceMotion: boolean = false;
  @Prop label: string = '';
  @Prop kind: DeviceKind = DeviceKind.ALL;
  @Prop selected: boolean = false;
  @Prop online: boolean = false;
  // The pill's measured width (the glass under it needs it in vp).
  @State pillWidth: number = 0;
  onTap: () => void = () => {
  };

  private textColour(): ResourceColor {
    return this.selected ? $r('app.color.pill_selected_text') : $r('sys.color.font_primary');
  }

  build() {
    Stack() {
      if (this.material && this.pillWidth > 0) {
        GlassPill({ pillWidth: this.pillWidth, pillHeight: CHIP_HEIGHT })
      }
      // The selected fill, sized to the measured width, never '100%' (inside
      // the sideways Scroll that stretched it across the row).
      Column()
        .width(this.pillWidth)
        .height(CHIP_HEIGHT)
        .borderRadius(CHIP_HEIGHT / 2)
        .backgroundColor($r('app.color.pill_selected_fill'))
        .opacity(this.selected ? 1 : 0)
        .animation(spring(this.reduceMotion))
      Row({ space: CHIP_ICON_GAP }) {
        DeviceGlyph({ kind: this.kind, selected: this.selected, glyphSize: CHIP_ICON_SIZE, colour: this.textColour() })
        Text(this.label)
          .fontSize(CHIP_FONT_SIZE)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.textColour())
          .maxLines(1)
          .animation(spring(this.reduceMotion))
        if (this.kind === DeviceKind.PEER) {
          Row()
            .width(CHIP_DOT)
            .height(CHIP_DOT)
            .borderRadius(CHIP_DOT / 2)
            .backgroundColor(onlineDotColor(this.online))
        }
      }
      .height(CHIP_HEIGHT)
      .padding({ left: CHIP_SIDE_PADDING, right: CHIP_SIDE_PADDING })
    }
    .height(CHIP_HEIGHT)
    .borderRadius(CHIP_HEIGHT / 2)
    .backgroundColor(this.material ? Color.Transparent : $r('sys.color.comp_background_primary'))
    .border({
      width: this.material || this.selected ? 0 : 0.5,
      color: $r('app.color.glass_stroke'),
      radius: CHIP_HEIGHT / 2
    })
    .onAreaChange((oldArea: Area, newArea: Area) => {
      const w: number = Math.round(Number(newArea.width));
      if (w !== this.pillWidth) {
        this.pillWidth = w;
      }
    })
    .accessibilityGroup(true)
    .accessibilitySelected(this.selected)
    .onClick(() => {
      this.onTap();
    })
  }
}

// Synced's device chips: All, then each device (see DeviceSources), separate
// glass pills 6 vp apart in a sideways scrolling row. The page owns the
// choice (DeviceChoices.onSelect).
@Component
export struct DeviceChips {
  @ObjectLink choices: DeviceChoices;
  private readonly scroller: Scroller = new Scroller();

  build() {
    Scroll(this.scroller) {
      Row({ space: CHIP_GAP }) {
        ForEach(this.choices.choices, (choice: DeviceChoice) => {
          DeviceChip({
            label: choice.label,
            kind: choice.kind,
            selected: this.choices.selected === choice.id,
            online: this.choices.isOnline(choice.id),
            onTap: () => {
              this.choices.onSelect(choice.id);
            }
          })
        }, (choice: DeviceChoice): string => choiceKey(choice))
      }
      .height(CHIP_HEIGHT)
      .padding({ left: ROW_GUTTER, right: ROW_GUTTER })
      .alignItems(VerticalAlign.Center)
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    // The row is exactly a pill tall, and a Scroll clips by default, which cut
    // the glass pills' shadow off above and below.
    .clip(false)
    .edgeEffect(EdgeEffect.Spring)
    .align(Alignment.Start)
    .width('100%')
    .height(CHIP_HEIGHT)
  }
}
