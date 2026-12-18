import { Discoverability } from '../identity/Discoverability';
import { common } from '@kit.AbilityKit';
import { resText } from '../i18n/Strings';
import { tapHaptic } from './Haptics';
import { COLOR_MODE_KEY } from './Motion';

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
// blue rather than the app's accent. labelled shows the setting's name before
// the mode, for the pairing title bar, where no row names it; capsuleHeight
// (when set) matches the bar's buttons. Labelled, it shrinks to fit.
//
// The parent owns the value: a pick calls onPick, and the parent passes the
// new mode back in `mode`.
//
// The system picks the capsule's material when the Select is made and does not
// change it on a light/dark switch (in the pairing title bar it stayed light in
// dark mode), so the Select is made again for each colour mode. It is not
// wrapped in a GlassSurface: with one around it, it opened its menu once and
// then no more taps reached it.
@Component
export struct DiscoverabilitySelect {
  @Prop @Watch('showMode') mode: Discoverability = 'on';
  @Prop accent: ResourceColor = $r('sys.color.brand');
  @Prop tint: ResourceColor = $r('sys.color.comp_background_tertiary');
  @StorageProp(COLOR_MODE_KEY) colorMode: number = -1;
  labelled: boolean = false;
  capsuleHeight: number = 0;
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

  private shownText(): ResourceStr {
    const label: Resource = CHOICES[indexOf(this.shown)].label;
    if (!this.labelled) return label;
    const context: common.Context = this.getUIContext().getHostContext()!;
    return resText(context, $r('app.string.discoverability_with_mode'), resText(context, label));
  }

  private options(): SelectOption[] {
    return CHOICES.map((c: Choice): SelectOption => {
      const option: SelectOption = { value: c.label };
      return option;
    });
  }

  build() {
    Stack() {
      ForEach([this.colorMode], () => {
        this.select()
      }, (mode: number) => `${mode}`)
    }
    .flexShrink(this.labelled ? 1 : 0)
  }

  @Builder
  select() {
    Select(this.options())
      .selected(indexOf(this.shown))
      .value(this.shownText())
      .height(this.capsuleHeight > 0 ? this.capsuleHeight : undefined)
      .flexShrink(this.labelled ? 1 : 0)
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
