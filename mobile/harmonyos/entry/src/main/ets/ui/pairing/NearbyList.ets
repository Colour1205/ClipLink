import { iconLabel } from '../IconLabel';
import { PingDot } from './PingDot';
import { NearbyPeer, fingerprintSpaced } from '../../pairing/PairingModel';

const LIST_GAP: number = 10;

// The pairing page's Nearby view: the whole page is the list of devices on
// the LAN that can be paired, one card each (glyph with the pinging dot,
// name, fingerprint, Pair). With none, a quiet mark in the middle.
@Component
export struct NearbyList {
  @Prop peers: NearbyPeer[] = [];
  @Prop accent: ResourceColor = $r('sys.color.brand');
  @Prop surface: ResourceColor = $r('app.color.card_surface');
  @Prop tint: ResourceColor = $r('sys.color.comp_background_tertiary');
  // Room under the title bar and over the floating buttons.
  @Prop topClearance: number = 0;
  @Prop bottomClearance: number = 0;
  @Prop maxContentWidth: number = 680;
  scroller: Scroller = new Scroller();
  onPair: (deviceId: string) => void = () => {
  };

  build() {
    Stack() {
      List({ space: LIST_GAP, scroller: this.scroller }) {
        // The clearances are spacer items, not content offsets: with offsets a
        // relayout of the list (a device coming or going) played a scroll from
        // the start offset (see Index's devicesContent). `space` follows each.
        ListItem() {
          Row().width('100%').height(Math.max(0, this.topClearance - LIST_GAP))
        }
        // Keyed by name too: a beacon that starts sending a name relabels its row.
        ForEach(this.peers, (peer: NearbyPeer) => {
          ListItem() {
            this.peerCard(peer)
          }
        }, (peer: NearbyPeer) => `${peer.deviceId}|${peer.name ?? ''}`)
        ListItem() {
          Row().width('100%').height(Math.max(0, this.bottomClearance - LIST_GAP))
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 16, right: 16 })
      .constraintSize({ maxWidth: this.maxContentWidth })
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
      if (this.peers.length === 0) {
        this.emptyMark()
      }
    }
    .width('100%')
    .height('100%')
    .alignContent(Alignment.Top)
  }

  @Builder
  peerCard(peer: NearbyPeer) {
    Row({ space: 14 }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        Stack() {
          Image($r('app.media.ic_device_desktop'))
            .width(20)
            .height(20)
        }
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor(this.tint)
        PingDot()
          .margin({ top: -2, right: -2 })
      }
      Column({ space: 2 }) {
        Text(peer.name ?? fingerprintSpaced(peer.fingerprint))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.font_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (peer.name !== null) {
          Text(fingerprintSpaced(peer.fingerprint))
            .fontSize(13)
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
      .height(36)
      .backgroundColor(this.accent)
      .onClick(() => {
        this.onPair(peer.deviceId);
      })
    }
    .width('100%')
    .padding({ left: 16, right: 12, top: 12, bottom: 12 })
    .borderRadius(18)
    .backgroundColor(this.surface)
  }

  // No devices yet: the device glyph on a soft disc with the dot pinging
  // beside it, centred in the room between the bars. No words.
  @Builder
  emptyMark() {
    Column() {
      Stack({ alignContent: Alignment.TopEnd }) {
        Stack() {
          Image($r('app.media.ic_empty_devices'))
            .width(34)
            .height(34)
        }
        .width(72)
        .height(72)
        .borderRadius(36)
        .backgroundColor(this.tint)
        PingDot()
          .margin({ top: 6, right: 6 })
      }
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.topClearance, bottom: this.bottomClearance })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .hitTestBehavior(HitTestMode.Transparent)
  }
}
