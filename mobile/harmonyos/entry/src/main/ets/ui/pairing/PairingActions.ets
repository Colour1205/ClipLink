import { iconLabel } from '../IconLabel';
import { GlassSurface } from '../GlassSurface';
import { MATERIAL_KEY } from '../Motion';
import { GlassSheetHeader, glassSheetOptions } from '../GlassSheet';

const BUTTON_W: number = 96;
const BUTTON_H: number = 60;
const PILL_PAD: number = 4;
const PILL_W: number = 3 * BUTTON_W + 2 * PILL_PAD;
const PILL_H: number = BUTTON_H + 2 * PILL_PAD;
const ADDRESS_INPUT_ID: string = 'pairAddressInput';

// How tall the floating row is: the page keeps this much more room under its
// content so the last row can scroll clear of it.
export const PAIRING_ACTIONS_HEIGHT: number = PILL_H;
// Air between the pill and the tab bar under it, as above the Synced paste dock.
export const PAIRING_ACTIONS_GAP: number = 10;

// The pairing page's three other ways, floating at the bottom centre on one
// piece of glass: Scan QR code, Enter address (a small sheet with the field
// and Connect) and Auto connect.
@Component
export struct PairingActions {
  @StorageProp(MATERIAL_KEY) material: boolean = false;
  @Prop accent: ResourceColor = $r('sys.color.brand');
  @Prop address: string = '';
  // A connect by address is under way.
  @Prop busy: boolean = false;
  @State private addressOpen: boolean = false;
  // The page's tap haptic, played on every tap here.
  haptic: () => void = () => {
  };
  onScan: () => void = () => {
  };
  onAddressChange: (value: string) => void = () => {
  };
  onConnect: () => Promise<void> = async () => {
  };
  onAutoConnect: () => void = () => {
  };

  build() {
    Stack() {
      GlassSurface() {
        Row() {
          this.action($r('sys.symbol.line_viewfinder'), $r('app.string.pairing_scan_button'), () => {
            this.onScan();
          })
          this.action($r('sys.symbol.keyboard'), $r('app.string.pairing_enter_address'), () => {
            this.addressOpen = true;
          })
          this.action($r('sys.symbol.link'), $r('app.string.me_auto_connect'), () => {
            this.onAutoConnect();
          })
        }
        .padding(PILL_PAD)
        .width(PILL_W)
        .height(PILL_H)
      }
    }
    .bindSheet($$this.addressOpen, this.addressSheet(), glassSheetOptions(this.material, () => {
      this.getUIContext().getFocusController().requestFocus(ADDRESS_INPUT_ID);
    }))
  }

  @Builder
  action(icon: Resource, label: Resource, onTap: () => void) {
    Column({ space: 4 }) {
      SymbolGlyph(icon)
        .fontSize(22)
        .fontColor([$r('sys.color.font_primary')])
      Text(label)
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width(BUTTON_W)
    .height(BUTTON_H)
    .padding({ left: 4, right: 4 })
    .borderRadius(BUTTON_H / 2)
    .justifyContent(FlexAlign.Center)
    .clickEffect({ level: ClickEffectLevel.MIDDLE })
    .accessibilityGroup(true)
    .onClick(() => {
      this.haptic();
      onTap();
    })
  }

  @Builder
  addressSheet() {
    Column() {
      GlassSheetHeader({
        title: $r('app.string.pairing_enter_address'),
        onClose: () => {
          this.haptic();
          this.addressOpen = false;
        }
      })
      Row({ space: 10 }) {
        TextInput({ placeholder: $r('app.string.pairing_address_placeholder'), text: this.address })
          .id(ADDRESS_INPUT_ID)
          .type(InputType.Normal)
          .fontSize(15)
          .height(44)
          .layoutWeight(1)
          .borderRadius(22)
          .backgroundColor($r('app.color.onb_card'))
          .border({ width: 0.5, color: $r('app.color.onb_line') })
          .fontColor($r('app.color.onb_ink'))
          .placeholderColor($r('app.color.onb_ink2'))
          .enterKeyType(EnterKeyType.Go)
          .enabled(!this.busy)
          .onChange((value: string) => {
            this.onAddressChange(value);
          })
          .onSubmit(() => {
            void this.connect();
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
          void this.connect();
        })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4, bottom: 24 })
    }
    .width('100%')
  }

  // The outcome is the page's toast; the sheet closes once the dial is done.
  private async connect(): Promise<void> {
    if (this.busy) return;
    this.haptic();
    // An empty field only gets the page's "enter an address": the sheet stays.
    const typed: boolean = this.address.trim().length > 0;
    await this.onConnect();
    if (typed) this.addressOpen = false;
  }
}
