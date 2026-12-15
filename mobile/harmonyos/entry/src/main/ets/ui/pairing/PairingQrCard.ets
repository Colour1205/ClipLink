import { iconLabel } from '../IconLabel';
import { fingerprintBlocks } from '../../pairing/PairingModel';

// The QR plate and the code drawn on it, wide and compact.
const PLATE_VP: number = 300;
const PLATE_COMPACT_VP: number = 210;
const QR_VP: number = 236;
const QR_COMPACT_VP: number = 170;
// The app icon over the middle of the code. QRCode has no error-correction
// setting, so the icon's white tile is kept to about 3.5% of the code's area,
// well inside what even the lowest level (7%) recovers.
const LOGO_TILE_VP: number = 44;
const LOGO_TILE_COMPACT_VP: number = 32;

// This device as the other one sees it: its glyph and name, the pairing QR
// with the app icon in the middle, the fingerprint in 4-character blocks, and
// Copy pairing info + Share. Compact (a phone) moves Copy and Share up beside
// the name as icon buttons.
@Component
export struct PairingQrCard {
  @Prop deviceName: ResourceStr = '';
  // The pairing link the QR encodes; empty until this device's key is ready.
  @Prop link: string = '';
  // "XXXX·XXXX"; empty until this device's key is ready.
  @Prop fingerprint: string = '';
  @Prop compact: boolean = false;
  @Prop accent: ResourceColor = $r('sys.color.brand');
  @Prop tint: ResourceColor = $r('sys.color.comp_background_tertiary');
  @Prop surface: ResourceColor = $r('app.color.card_surface');
  onCopy: () => void = () => {
  };
  onShare: () => void = () => {
  };

  build() {
    Column({ space: this.compact ? 12 : 22 }) {
      this.header()
      this.code()
      this.fingerprintRow()
      if (!this.compact) {
        Row({ space: 10 }) {
          Button() {
            iconLabel({ icon: $r('sys.symbol.rectangle_on_rectangle'), label: $r('app.string.pairing_copy_info'), color: this.accent })
          }
          .height(44)
          .backgroundColor(this.tint)
          .enabled(this.link.length > 0)
          .onClick(() => {
            this.onCopy();
          })
          this.roundButton($r('sys.symbol.share'), $r('app.string.pairing_share'), 44, () => {
            this.onShare();
          })
        }
      }
    }
    .width('100%')
    .padding(this.compact ? 16 : 32)
    .borderRadius(this.compact ? 24 : 28)
    .backgroundColor(this.surface)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  header() {
    Row({ space: this.compact ? 10 : 12 }) {
      Stack() {
        Image($r('app.media.ic_device_phone'))
          .width(this.compact ? 18 : 24)
          .height(this.compact ? 18 : 24)
      }
      .width(this.compact ? 36 : 48)
      .height(this.compact ? 36 : 48)
      .borderRadius(this.compact ? 18 : 24)
      .backgroundColor(this.tint)
      Column({ space: 2 }) {
        Text(this.deviceName)
          .fontSize(this.compact ? 16 : 18)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.font_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (!this.compact) {
          Text($r('app.string.synced_this_device'))
            .fontSize(13)
            .fontColor($r('sys.color.font_secondary'))
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      if (this.compact) {
        this.roundButton($r('sys.symbol.share'), $r('app.string.pairing_share'), 40, () => {
          this.onShare();
        })
        this.roundButton($r('sys.symbol.rectangle_on_rectangle'), $r('app.string.pairing_copy_info'), 40, () => {
          this.onCopy();
        })
      }
    }
    .width('100%')
  }

  // Black on a white plate in both themes: scanners read dark on light.
  @Builder
  code() {
    Stack() {
      if (this.link.length > 0) {
        QRCode(this.link)
          .width(this.compact ? QR_COMPACT_VP : QR_VP)
          .height(this.compact ? QR_COMPACT_VP : QR_VP)
          .color(Color.Black)
          .backgroundColor(Color.White)
        Stack() {
          Image($r('app.media.startIcon'))
            .width((this.compact ? LOGO_TILE_COMPACT_VP : LOGO_TILE_VP) - 8)
            .height((this.compact ? LOGO_TILE_COMPACT_VP : LOGO_TILE_VP) - 8)
            .borderRadius(this.compact ? 7 : 9)
        }
        .width(this.compact ? LOGO_TILE_COMPACT_VP : LOGO_TILE_VP)
        .height(this.compact ? LOGO_TILE_COMPACT_VP : LOGO_TILE_VP)
        .borderRadius(this.compact ? 10 : 12)
        .backgroundColor(Color.White)
        .shadow({ radius: 8, color: '#26182431', offsetY: 2 })
      }
    }
    .width(this.compact ? PLATE_COMPACT_VP : PLATE_VP)
    .height(this.compact ? PLATE_COMPACT_VP : PLATE_VP)
    .borderRadius(this.compact ? 24 : 28)
    .backgroundColor(Color.White)
  }

  @Builder
  fingerprintRow() {
    Row({ space: this.compact ? 6 : 8 }) {
      SymbolGlyph($r('sys.symbol.touchid'))
        .fontSize(this.compact ? 16 : 18)
        .fontColor([$r('sys.color.font_secondary')])
      if (this.fingerprint.length > 0) {
        ForEach(fingerprintBlocks(this.fingerprint), (block: string) => {
          Text(block)
            .fontSize(this.compact ? 18 : 22)
            .fontWeight(FontWeight.Medium)
            .letterSpacing(2)
            .fontColor($r('sys.color.font_primary'))
            .padding(this.compact ? { left: 10, right: 10, top: 4, bottom: 4 } : { left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(this.compact ? 8 : 10)
            .backgroundColor($r('sys.color.comp_background_tertiary'))
        }, (block: string, index: number) => `${index}:${block}`)
      } else {
        Text($r('app.string.me_generating_identity'))
          .fontSize(14)
          .fontColor($r('sys.color.font_secondary'))
      }
    }
    .accessibilityGroup(true)
  }

  @Builder
  roundButton(icon: Resource, label: Resource, size: number, onTap: () => void) {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph(icon)
        .fontSize(18)
        .fontColor([this.accent])
    }
    .width(size)
    .height(size)
    .backgroundColor(this.tint)
    .enabled(this.link.length > 0)
    .accessibilityText(label)
    .onClick(() => {
      onTap();
    })
  }
}
