import { REDUCE_MOTION_KEY, spring } from './Motion';
import { onlineDotColor } from './DeviceChoices';
import { DeviceKind } from '../synced/DeviceChoiceModel';
import { DeviceGlyph } from './DeviceGlyph';

export const SIDEBAR_ROW_HEIGHT: number = 44;
const SYMBOL_SIZE: number = 20;
const DOT_SIZE: number = 8;
const DOT_RING: number = 2;

// One row of the wide window's sidebar (AnyWallet's SidebarRow): a symbol and
// a label in a capsule. Selected, the capsule is the solid grayscale pill of
// the device chips, fading in on a quick spring. A device row ends with its
// online dot, ringed in the row's own colour so it reads on either fill.
@Component
export struct SidebarRow {
  @StorageProp(REDUCE_MOTION_KEY) reduceMotion: boolean = false;
  @Prop selected: boolean = false;
  @Prop symbol: Resource = $r('sys.symbol.rectangle_on_rectangle');
  // A device row draws its device's glyph in place of `symbol`.
  @Prop device: boolean = false;
  @Prop kind: DeviceKind = DeviceKind.ALL;
  @Prop label: ResourceStr = '';
  @Prop showDot: boolean = false;
  @Prop online: boolean = false;
  // The sidebar's own background, for the dot's ring when not selected.
  @Prop surface: ResourceColor = Color.Transparent;
  // Position in the keyboard's Tab order (1-based).
  order: number = 0;
  onTap: () => void = () => {
  };

  private colour(): ResourceColor {
    return this.selected ? $r('app.color.pill_selected_text') : $r('sys.color.font_primary');
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      Column()
        .width('100%')
        .height(SIDEBAR_ROW_HEIGHT)
        .borderRadius(SIDEBAR_ROW_HEIGHT / 2)
        .backgroundColor($r('app.color.pill_selected_fill'))
        .opacity(this.selected ? 1 : 0)
        .animation(spring(this.reduceMotion))
      Row({ space: 12 }) {
        if (this.device) {
          DeviceGlyph({ kind: this.kind, selected: this.selected, glyphSize: SYMBOL_SIZE, colour: this.colour() })
        } else {
          SymbolGlyph(this.symbol)
            .fontSize(SYMBOL_SIZE)
            .fontColor([this.colour()])
        }
        Text(this.label)
          .fontSize(16)
          .fontWeight(this.selected ? 600 : FontWeight.Medium)
          .fontColor(this.colour())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (this.showDot) {
          Row()
            .width(DOT_SIZE + 2 * DOT_RING)
            .height(DOT_SIZE + 2 * DOT_RING)
            .borderRadius(DOT_SIZE / 2 + DOT_RING)
            .backgroundColor(onlineDotColor(this.online))
            .border({
              width: DOT_RING,
              color: this.selected ? $r('app.color.pill_selected_fill') : this.surface
            })
        }
      }
      .height(SIDEBAR_ROW_HEIGHT)
      .padding({ left: 14, right: 12 })
    }
    .width('100%')
    .height(SIDEBAR_ROW_HEIGHT)
    .borderRadius(SIDEBAR_ROW_HEIGHT / 2)
    .hoverEffect(HoverEffect.Highlight)
    .focusable(true)
    .tabIndex(this.order)
    .accessibilityGroup(true)
    .accessibilitySelected(this.selected)
    .onClick(() => {
      this.onTap();
    })
  }
}
