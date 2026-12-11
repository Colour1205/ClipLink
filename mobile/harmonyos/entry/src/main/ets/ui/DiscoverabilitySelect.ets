import { Discoverability } from '../identity/Discoverability';
import { tapHaptic } from './Haptics';

class Choice {
  readonly mode: Discoverability;
  readonly label: Resource;

  constructor(mode: Discoverability, label: Resource) {
    this.mode = mode;
    this.label = label;
  }
}

const CHOICES: Choice[] = [
  new Choice('on', $r('app.string.common_on')),
  new Choice('pairing', $r('app.string.discoverability_pairing')),
  new Choice('off', $r('app.string.common_off')),
];

function indexOf(mode: Discoverability): number {
  return Math.max(0, CHOICES.findIndex((c: Choice) => c.mode === mode));
}

// The Discoverability picker: the stock ArkUI Select, as AnyWallet's
// ChoiceSelect draws its pick-one rows. With UIMaterial on in module.json5 the
// system gives it the glass capsule and the glass menu, so nothing is styled
// but the picked option's tint and text, which would otherwise be the system
// blue rather than the app's accent. compact is the small capsule the pairing
// page shows under its switch.
//
// The parent owns the value: a pick calls onPick, and the parent passes the
// new mode back in `mode`.
@Component
export struct DiscoverabilitySelect {
  @Prop @Watch('showMode') mode: Discoverability = 'on';
  @Prop accent: ResourceColor = $r('sys.color.brand');
  @Prop tint: ResourceColor = $r('sys.color.comp_background_tertiary');
  compact: boolean = false;
  // What the Select shows: the parent's value, or for a moment the pick it
  // has not passed back yet.
  @State private shown: Discoverability = 'on';
  onPick: (mode: Discoverability) => void = () => {
  };

  aboutToAppear(): void {
    this.shown = this.mode;
  }

  showMode(): void {
    this.shown = this.mode;
  }

  private options(): SelectOption[] {
    return CHOICES.map((c: Choice): SelectOption => {
      const option: SelectOption = { value: c.label };
      return option;
    });
  }

  build() {
    Select(this.options())
      .selected(indexOf(this.shown))
      .value(CHOICES[indexOf(this.shown)].label)
      .controlSize(this.compact ? ControlSize.SMALL : ControlSize.NORMAL)
      .selectedOptionBgColor(this.tint)
      .selectedOptionFontColor(this.accent)
      .accessibilityText($r('app.string.me_discoverability'))
      .onSelect((index: number) => {
        const picked: Choice | undefined = CHOICES[index];
        if (picked === undefined || picked.mode === this.mode) return;
        tapHaptic();
        this.shown = picked.mode;
        this.onPick(picked.mode);
      })
  }
}
