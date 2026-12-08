import { ROOT_TABS, sidebarDeviceSelected, sidebarTabSelected } from '../synced/RootTabs';
import { DeviceChoices } from './DeviceChoices';
import { DeviceChoice, DeviceKind, choiceKey } from '../synced/DeviceChoiceModel';
import { SidebarRow } from './SidebarRow';
import { rootTabLabel, rootTabSymbol } from './TabBars';

// The sidebar's gutters (vp): the rows' capsules sit this far from its edges.
const GUTTER: number = 12;
// Room above the first row under the status bar: the title bar's height, so
// the first row lines up with the titles.
const TOP_GAP: number = 56;
const SURFACE: Resource = $r('sys.color.background_primary');

// The wide window's sidebar (AnyWallet's ShellSidebar), in place of the
// floating tab bar and Synced's device chips: Synced, Devices and Me, a
// hairline, then one row per device (the chips' list, without All). A device
// row shows Synced narrowed to it; the Synced row shows every device. The
// page owns the tab and the choice.
@Component
export struct ShellSidebar {
  @Prop tab: number = 0;
  @Prop topInset: number = 0;
  @Prop bottomInset: number = 0;
  @ObjectLink choices: DeviceChoices;
  onTab: (index: number) => void = (index: number) => {
  };

  private devices(): DeviceChoice[] {
    return this.choices.choices.filter((c: DeviceChoice) => c.kind !== DeviceKind.ALL);
  }

  build() {
    Scroll() {
      Column({ space: 2 }) {
        ForEach(ROOT_TABS, (index: number) => {
          SidebarRow({
            selected: sidebarTabSelected(index, this.tab, this.choices.selected),
            symbol: rootTabSymbol(index, sidebarTabSelected(index, this.tab, this.choices.selected)),
            label: rootTabLabel(index),
            order: index + 1,
            onTap: () => {
              this.onTab(index);
            }
          })
        }, (index: number): string => `tab:${index}`)
        if (this.devices().length > 0) {
          Divider()
            .strokeWidth(0.5)
            .color($r('app.color.divider'))
            .margin({ top: 10, bottom: 10, left: 14, right: 14 })
        }
        ForEach(this.devices(), (choice: DeviceChoice, i: number) => {
          SidebarRow({
            selected: sidebarDeviceSelected(choice.id, this.tab, this.choices.selected),
            device: true,
            kind: choice.kind,
            label: choice.label,
            showDot: choice.kind === DeviceKind.PEER,
            online: this.choices.isOnline(choice.id),
            surface: SURFACE,
            order: ROOT_TABS.length + i + 1,
            onTap: () => {
              this.choices.onSelect(choice.id);
            }
          })
        }, (choice: DeviceChoice): string => choiceKey(choice))
      }
      .width('100%')
      .padding({ top: this.topInset + TOP_GAP, bottom: this.bottomInset + 24, left: GUTTER, right: GUTTER })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .backgroundColor(SURFACE)
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
  }
}
