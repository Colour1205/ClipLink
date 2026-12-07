import { iconLabel } from '../IconLabel';
import { REDUCE_MOTION_KEY, spring } from '../Motion';

const ADDRESS_INPUT_ID: string = 'pairAddressInput';

// The two other ways to pair, as big tiles: Scan QR code, and Enter address,
// which opens an address field and Connect underneath. The last scan's
// outcome shows under them.
@Component
export struct PairTiles {
  @StorageProp(REDUCE_MOTION_KEY) reduceMotion: boolean = false;
  @Prop compact: boolean = false;
  @Prop accent: ResourceColor = $r('sys.color.brand');
  @Prop surface: ResourceColor = $r('app.color.card_surface');
  @Prop address: string = '';
  // A connect by address is under way.
  @Prop busy: boolean = false;
  @Prop status: string = '';
  @State private addressOpen: boolean = false;
  // The page's tap haptic, played on every tap here.
  haptic: () => void = () => {
  };
  onScan: () => void = () => {
  };
  onAddressChange: (value: string) => void = () => {
  };
  onConnect: () => void = () => {
  };

  private toggleAddress(): void {
    this.haptic();
    const opening: boolean = !this.addressOpen;
    this.getUIContext().animateTo(spring(this.reduceMotion), () => {
      this.addressOpen = opening;
    });
    if (opening) {
      setTimeout(() => {
        this.getUIContext().getFocusController().requestFocus(ADDRESS_INPUT_ID);
      }, 0);
    }
  }

  build() {
    Column({ space: this.compact ? 12 : 16 }) {
      Row({ space: this.compact ? 12 : 16 }) {
        // ClipLink's own QR art (as on Me's pairing row), in white for the
        // accent fill: stroke-drawn SVGs cannot be tinted with fillColor.
        this.tile($r('app.media.ic_settings_qr_on'), $r('app.string.pairing_scan_button'), true, () => {
          this.haptic();
          this.onScan();
        })
        this.tile($r('sys.symbol.keyboard'), $r('app.string.pairing_enter_address'), false, () => {
          this.toggleAddress();
        })
      }
      .width('100%')
      if (this.addressOpen) {
        this.addressRow()
      }
      if (this.status.length > 0) {
        Text(this.status)
          .fontSize(13)
          .fontColor($r('sys.color.font_secondary'))
          .width('100%')
          .padding({ left: 4, right: 4 })
      }
    }
    .width('100%')
  }

  @Builder
  tile(icon: Resource, label: Resource, filled: boolean, onTap: () => void) {
    Column() {
      if (filled) {
        Image(icon)
          .width(this.compact ? 26 : 32)
          .height(this.compact ? 26 : 32)
      } else {
        SymbolGlyph(icon)
          .fontSize(this.compact ? 24 : 30)
          .fontColor([this.accent])
      }
      Text(label)
        .fontSize(this.compact ? 15 : 17)
        .fontWeight(FontWeight.Medium)
        .fontColor(filled ? $r('sys.color.font_on_primary') : $r('sys.color.font_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .height(this.compact ? 88 : 132)
    .padding(this.compact ? { left: 16, right: 16, top: 14, bottom: 14 } : 20)
    .borderRadius(this.compact ? 22 : 24)
    .backgroundColor(filled ? this.accent : this.surface)
    .justifyContent(FlexAlign.SpaceBetween)
    .alignItems(HorizontalAlign.Start)
    .clickEffect({ level: ClickEffectLevel.MIDDLE })
    .accessibilityGroup(true)
    .onClick(() => {
      onTap();
    })
  }

  @Builder
  addressRow() {
    Row({ space: 10 }) {
      TextInput({ placeholder: $r('app.string.pairing_address_placeholder'), text: this.address })
        .id(ADDRESS_INPUT_ID)
        .type(InputType.Normal)
        .fontSize(15)
        .height(44)
        .layoutWeight(1)
        .borderRadius(22)
        .backgroundColor($r('sys.color.comp_background_tertiary'))
        .enterKeyType(EnterKeyType.Go)
        .enabled(!this.busy)
        .onChange((value: string) => {
          this.onAddressChange(value);
        })
        .onSubmit(() => {
          this.connect();
        })
      Button() {
        iconLabel({
          icon: $r('sys.symbol.arrow_right'),
          label: this.busy ? $r('app.string.pairing_connecting') : $r('app.string.pairing_by_address_button'),
          color: $r('sys.color.font_on_primary'),
        })
      }
      .height(44)
      .backgroundColor(this.accent)
      .enabled(!this.busy)
      .onClick(() => {
        this.connect();
      })
    }
    .width('100%')
    .padding(12)
    .borderRadius(24)
    .backgroundColor(this.surface)
    .transition(TransitionEffect.OPACITY)
  }

  private connect(): void {
    if (this.busy) return;
    this.haptic();
    this.onConnect();
  }
}
