import uiMaterial from '@ohos.arkui.uiMaterial';
import { iconLabel } from './IconLabel';

// The settings page's sizes (Index's settings rows).
const ICON_VP: number = 20;
const ROW_MIN_VP: number = 52;
const SWITCH_W: number = 36;
const SWITCH_H: number = 24;
const CARD_RADIUS: number = 20;
const MAX_WIDTH_VP: number = 680;

// Auto connect: the switch at the top, then the passcode as it was (set,
// change, clear). The page holds no state of its own: Index keeps it, so the
// page opened from Me and the one opened from pairing show the same thing.
@Component
export struct AutoConnectPage {
  // The switch as shown: on, or on while a first passcode is being asked for.
  @Prop switchOn: boolean = false;
  @Prop hasPasscode: boolean = false;
  // Typing a passcode: a first one (asked for by the switch) or a new one.
  @Prop editing: boolean = false;
  // A Set still deriving its key (seconds).
  @Prop setting: boolean = false;
  @Prop input: string = '';
  @Prop accent: ResourceColor = $r('sys.color.brand');
  @Prop tint: ResourceColor = $r('sys.color.comp_background_tertiary');
  @Prop surface: ResourceColor = $r('app.color.card_surface');
  @Prop topClearance: number = 0;
  @Prop bottomClearance: number = 0;
  scroller: Scroller = new Scroller();
  haptic: () => void = () => {
  };
  onToggle: (isOn: boolean) => void = () => {
  };
  onInput: (value: string) => void = () => {
  };
  onSet: () => void = () => {
  };
  onCancel: () => void = () => {
  };
  onChangePasscode: () => void = () => {
  };
  onClearPasscode: () => void = () => {
  };

  build() {
    Scroll(this.scroller) {
      Column({ space: 16 }) {
        this.switchCard()
        if (this.switchOn || this.hasPasscode) {
          this.passcodeCard()
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.topClearance, bottom: this.bottomClearance })
      .constraintSize({ maxWidth: MAX_WIDTH_VP })
      .alignItems(HorizontalAlign.Start)
    }
    .scrollBar(BarState.Off)
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  switchCard() {
    Row({ space: 12 }) {
      SymbolGlyph($r('sys.symbol.link'))
        .fontSize(ICON_VP)
        .fontColor([$r('sys.color.font_primary')])
      Text($r('app.string.me_auto_connect'))
        .fontSize(15)
        .fontColor($r('sys.color.font_primary'))
        .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.switchOn })
        .width(SWITCH_W)
        .height(SWITCH_H)
        .selectedColor(this.accent)
        .systemMaterial(new uiMaterial.ImmersiveMaterial())
        .enabled(!this.setting)
        .accessibilityText($r('app.string.me_auto_connect'))
        .onChange((isOn: boolean) => {
          if (isOn === this.switchOn) return;
          this.haptic();
          this.onToggle(isOn);
        })
    }
    .width('100%')
    .constraintSize({ minHeight: ROW_MIN_VP })
    .padding({ left: 16, right: 12, top: 8, bottom: 8 })
    .borderRadius(CARD_RADIUS)
    .backgroundColor(this.surface)
  }

  @Builder
  passcodeCard() {
    Column({ space: 10 }) {
      if (this.hasPasscode && !this.editing) {
        Text($r('app.string.passcode_is_set')).fontSize(15).fontColor($r('sys.color.confirm'))
        // Clearing only stops this device proving the passcode to new
        // devices: ones it already trusted stay trusted. Both wait for a Set
        // still deriving.
        Row({ space: 10 }) {
          Button() {
            iconLabel({ icon: $r('sys.symbol.square_and_pencil'), label: $r('app.string.passcode_change'), color: this.accent })
          }
          .height(40)
          .backgroundColor(this.tint)
          .enabled(!this.setting)
          .onClick(() => {
            this.haptic();
            this.onChangePasscode();
          })
          Button() {
            iconLabel({ icon: $r('sys.symbol.trash'), label: $r('app.string.passcode_clear'), color: $r('sys.color.warning') })
          }
          .height(40)
          .backgroundColor($r('sys.color.comp_background_tertiary'))
          .enabled(!this.setting)
          .onClick(() => {
            this.haptic();
            this.onClearPasscode();
          })
        }
      } else {
        TextInput({
          placeholder: this.hasPasscode ? $r('app.string.passcode_placeholder_new') : $r('app.string.passcode_placeholder'),
          text: this.input
        })
          .type(InputType.Password)
          .fontSize(15)
          .enabled(!this.setting)
          .onChange((value: string) => {
            this.onInput(value);
          })
          .onSubmit(() => {
            this.set();
          })
        Row({ space: 10 }) {
          Button() {
            iconLabel({
              icon: $r('sys.symbol.checkmark'),
              label: this.setting ? $r('app.string.passcode_setting') : $r('app.string.passcode_set'),
              color: $r('sys.color.font_on_primary'),
            })
          }
          .height(40)
          .backgroundColor(this.accent)
          .enabled(!this.setting)
          .onClick(() => {
            this.set();
          })
          if (this.editing) {
            Button() {
              iconLabel({ icon: $r('sys.symbol.xmark'), label: $r('app.string.common_cancel'), color: $r('sys.color.font_secondary') })
            }
            .height(40)
            .backgroundColor($r('sys.color.comp_background_tertiary'))
            .enabled(!this.setting)
            .onClick(() => {
              this.haptic();
              this.onCancel();
            })
          }
        }
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(CARD_RADIUS)
    .backgroundColor(this.surface)
    .alignItems(HorizontalAlign.Start)
  }

  private set(): void {
    if (this.setting) return;
    this.haptic();
    this.onSet();
  }
}
