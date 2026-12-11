// The waiting pairing request as a dialog: Trust or Ignore. A custom dialog
// rather than the system alert because the system alert can't be closed from
// code, and a request that expires or is withdrawn (this device turned
// hidden) must take its dialog with it.

import { iconLabel } from '../IconLabel';
import { tapHaptic } from '../Haptics';

@CustomDialog
export struct PairingRequestDialog {
  // Optional: the framework injects it (see the note on SelectTextDialog in Index.ets).
  controller?: CustomDialogController;
  title: string = '';
  message: string = '';
  onTrust: () => void = () => {};
  onIgnore: () => void = () => {};

  build() {
    Column({ space: 16 }) {
      Text(this.title)
        .fontSize(20)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary'))
        .width('100%')
      Text(this.message)
        .fontSize(14)
        .fontColor($r('sys.color.font_secondary'))
        .width('100%')
      Row({ space: 12 }) {
        Button() {
          iconLabel({ icon: $r('sys.symbol.xmark'), label: $r('app.string.pairing_ignore'), color: $r('sys.color.font_primary') })
        }
        .layoutWeight(1)
        .height(40)
        .backgroundColor($r('sys.color.comp_background_tertiary'))
        .onClick(() => { tapHaptic(); this.controller?.close(); this.onIgnore(); })
        Button() {
          iconLabel({ icon: $r('sys.symbol.checkmark'), label: $r('app.string.pairing_trust'), color: $r('sys.color.font_on_primary') })
        }
        .layoutWeight(1)
        .height(40)
        .backgroundColor($r('sys.color.comp_background_emphasize'))
        .onClick(() => { tapHaptic(); this.controller?.close(); this.onTrust(); })
      }
      .width('100%')
    }
    .width('100%')
    .padding(24)
  }
}
