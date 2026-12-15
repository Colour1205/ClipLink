import { Discoverability } from '../../identity/Discoverability';
import { DiscoverabilitySelect } from '../DiscoverabilitySelect';
import { TitleBarStack } from '../TitleBarStack';

// The HDS title bar's back and menu buttons: 40 vp high, 24 vp in from the
// pane's edge (measured with uitest dumpLayout on the tablet emulator). The
// Select sits where a menu button would, at the same height.
const BAR_BUTTON_VP: number = 40;
const BAR_EDGE_VP: number = 24;
// The back button and the "Pair a device" title at the row's start (170 vp
// on the tablet emulator) and a gap: on a narrow pane the Select shrinks and
// ends its text with an ellipsis rather than covering the title.
const TITLE_RESERVE_VP: number = 184;

// What the Discoverability select in the pairing title bar follows: the mode,
// the page's accent, and what a pick does.
@Observed
export class DiscoverabilityBarParams {
  mode: Discoverability = 'on';
  accent: ResourceColor = $r('sys.color.brand');
  tint: ResourceColor = $r('sys.color.comp_background_tertiary');
  onPick: (mode: Discoverability) => void = () => {
  };
}

@Component
struct DiscoverabilityBarSelect {
  @ObjectLink params: DiscoverabilityBarParams;

  build() {
    DiscoverabilitySelect({
      mode: this.params.mode,
      accent: this.params.accent,
      tint: this.params.tint,
      labelled: true,
      capsuleHeight: BAR_BUTTON_VP,
      onPick: (mode: Discoverability) => { this.params.onPick(mode); },
    })
  }
}

// The global builder HDS gets through ComponentContent (one root node). It
// spans the bar's row, so taps beside the Select fall through to the back
// button under it.
@Builder
function discoverabilityBarContent(params: DiscoverabilityBarParams) {
  Row() {
    DiscoverabilityBarSelect({ params: params })
  }
  .width('100%')
  .height('100%')
  .padding({ left: TITLE_RESERVE_VP, right: BAR_EDGE_VP })
  .justifyContent(FlexAlign.End)
  .alignItems(VerticalAlign.Center)
  .hitTestBehavior(HitTestMode.Transparent)
}

export function makeDiscoverabilityBar(uiContext: UIContext,
  params: DiscoverabilityBarParams): TitleBarStack<DiscoverabilityBarParams> {
  return new TitleBarStack<DiscoverabilityBarParams>(uiContext, wrapBuilder(discoverabilityBarContent), params);
}
