import { DeviceKind } from '../synced/DeviceChoiceModel';

// The glyph of a device chip or sidebar row. A device draws ClipLink's own
// art, picked as the Devices tab picks it (this device a phone, any other a
// desktop); All draws a system symbol. The art is stroke-drawn, which
// Image.fillColor cannot tint, so a selected pill swaps to the `_on` asset
// drawn in the pill's text colour (a base/dark pair, like the rest).
@Component
export struct DeviceGlyph {
  @Prop kind: DeviceKind = DeviceKind.ALL;
  @Prop selected: boolean = false;
  @Prop glyphSize: number = 16;
  @Prop colour: ResourceColor = Color.Black;

  build() {
    if (this.kind === DeviceKind.ALL) {
      SymbolGlyph($r('sys.symbol.square_grid_2x2'))
        .fontSize(this.glyphSize)
        .fontWeight(FontWeight.Medium)
        .fontColor([this.colour])
    } else {
      Image(deviceImage(this.kind, this.selected))
        .width(this.glyphSize)
        .height(this.glyphSize)
        .draggable(false)
    }
  }
}

function deviceImage(kind: DeviceKind, selected: boolean): Resource {
  if (kind === DeviceKind.OWN) {
    return selected ? $r('app.media.ic_device_phone_on') : $r('app.media.ic_device_phone');
  }
  return selected ? $r('app.media.ic_device_desktop_on') : $r('app.media.ic_device_desktop');
}
