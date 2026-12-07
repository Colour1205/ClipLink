import { iconLabel } from '../IconLabel';
import { PingDot } from './PingDot';
import { NearbyPeer, fingerprintSpaced } from '../../pairing/PairingModel';

// "Nearby" with its pinging dot, then one row per device on the LAN that can
// be paired: its glyph, name and fingerprint, and a Pair button.
@Component
export struct NearbyCard {
  @Prop peers: NearbyPeer[] = [];
  @Prop compact: boolean = false;
  @Prop accent: ResourceColor = $r('sys.color.brand');
  @Prop surface: ResourceColor = $r('app.color.card_surface');
  onPair: (deviceId: string) => void = () => {
  };

  build() {
    Column() {
      Row({ space: 10 }) {
        PingDot()
        Text($r('app.string.pairing_nearby'))
          .fontSize(this.compact ? 16 : 17)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.font_primary'))
      }
      .width('100%')
      .padding({ bottom: 6 })
      // Keyed by name too: a beacon that starts sending a name relabels its row.
      ForEach(this.peers, (peer: NearbyPeer) => {
        this.peerRow(peer)
      }, (peer: NearbyPeer) => `${peer.deviceId}|${peer.name ?? ''}`)
    }
    .width('100%')
    .padding(this.compact ? { left: 16, right: 16, top: 14, bottom: 6 } : { left: 24, right: 24, top: 22, bottom: 12 })
    .borderRadius(this.compact ? 24 : 28)
    .backgroundColor(this.surface)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  peerRow(peer: NearbyPeer) {
    Row({ space: this.compact ? 12 : 14 }) {
      Stack() {
        Image($r('app.media.ic_device_desktop'))
          .width(this.compact ? 18 : 20)
          .height(this.compact ? 18 : 20)
      }
      .width(this.compact ? 36 : 40)
      .height(this.compact ? 36 : 40)
      .borderRadius(this.compact ? 18 : 20)
      .backgroundColor($r('sys.color.comp_background_tertiary'))
      Column({ space: 2 }) {
        Text(peer.name ?? fingerprintSpaced(peer.fingerprint))
          .fontSize(this.compact ? 15 : 16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.font_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (peer.name !== null) {
          Text(fingerprintSpaced(peer.fingerprint))
            .fontSize(this.compact ? 12 : 13)
            .letterSpacing(1)
            .fontColor($r('sys.color.font_secondary'))
            .maxLines(1)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Button() {
        iconLabel({ icon: $r('sys.symbol.link'), label: $r('app.string.pairing_pair'), color: $r('sys.color.font_on_primary') })
      }
      .height(this.compact ? 34 : 36)
      .backgroundColor(this.accent)
      .onClick(() => {
        this.onPair(peer.deviceId);
      })
    }
    .width('100%')
    .padding({ top: 10, bottom: 10 })
    .border({ width: { top: 0.5 }, color: { top: $r('app.color.divider') } })
  }
}
