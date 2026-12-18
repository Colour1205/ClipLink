import { LengthMetrics } from '@kit.ArkUI';
import uiMaterial from '@ohos.arkui.uiMaterial';
import { GlassSurface } from './GlassSurface';

// A small sheet in the app's glass, as the first-launch sheet is drawn: the
// system's immersive material with the same tint, mask and corners, solid
// where the device has no material. It brings no title or close button of its
// own (the system's draw on a solid band); the content draws a GlassSheetHeader.
const SHEET_RADIUS_VP: number = 32;

export function glassSheetOptions(material: boolean, onAppear: () => void = () => {}): SheetOptions {
  const options: SheetOptions = {
    height: SheetSize.FIT_CONTENT,
    preferType: SheetType.BOTTOM,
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
    onAppear: onAppear,
  };
  return options;
}

const CLOSE_SIZE: number = 40;

// The sheet's title and a round close button beside it.
@Component
export struct GlassSheetHeader {
  @Prop title: ResourceStr = '';
  onClose: () => void = () => {};

  build() {
    Row() {
      Text(this.title)
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.onb_ink'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      // A round piece of the same glass as the app's pills, with their light
      // and squash under the finger.
      Stack() {
        GlassSurface() {
          Column() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(18)
              .fontColor([$r('app.color.onb_ink')])
          }
          .width(CLOSE_SIZE)
          .height(CLOSE_SIZE)
          .justifyContent(FlexAlign.Center)
        }
      }
      .accessibilityGroup(true)
      .accessibilityText($r('app.string.common_close'))
      .onClick(() => {
        this.onClose();
      })
    }
    .width('100%')
    .padding({ left: 20, right: 16, top: 16, bottom: 12 })
  }
}
