// The parts of the Synced page's "Files & media" section that need nothing
// from the page: its header row, the "Clips" heading under the tiles, and the
// face of a file tile. The tiles' gestures, menu and drag are the cards' own
// and stay with them in Index (see filesTile).
import { REDUCE_MOTION_KEY, spring } from './Motion';
import {
  CLIPS_HEADING_VP, STRIP_HEADER_VP, STRIP_TILES_PAD_VP, filesSectionHeightVp, stripGapVp, stripTileVp
} from '../synced/FilesMedia';

// The whole "Files & media" section at the top of the clip list: the header,
// the sideways strip of tiles (the page's, through `tiles`) and the "Clips"
// heading. Its height is fixed for a layout (see filesSectionHeightVp), and
// the tiles fold away inside it. It reaches out over the list's side gutter
// (`gutter`, the list's own padding), so tiles slide to the window's edge
// while the headings and the first tile line up with the cards.
@Component
export struct FilesSection {
  @Prop count: number = 0;
  @Prop collapsed: boolean = false;
  @Prop wide: boolean = false;
  @Prop clipsCount: number = 0;
  @Prop showClips: boolean = false;
  @Prop gutter: number = 16;
  onToggle: () => void = () => {
  };
  @BuilderParam tiles: () => void = this.noTiles;

  @Builder
  noTiles() {
  }

  build() {
    Column() {
      FilesSectionHeader({ count: this.count, collapsed: this.collapsed, wide: this.wide, onToggle: this.onToggle })
        .padding({ left: this.gutter, right: this.gutter })
      if (!this.collapsed) {
        Scroll() {
          Row({ space: stripGapVp(this.wide) }) {
            this.tiles()
          }
          .padding({ left: this.gutter, right: this.gutter, top: STRIP_TILES_PAD_VP, bottom: STRIP_TILES_PAD_VP })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
        .align(Alignment.Start)
        .width('100%')
        .height(stripTileVp(this.wide) + 2 * STRIP_TILES_PAD_VP)
      }
      if (this.showClips) {
        ClipsHeading({ count: this.clipsCount, wide: this.wide })
          .padding({ left: this.gutter, right: this.gutter })
      }
    }
    .width(`calc(100% + ${2 * this.gutter}vp)`)
    .margin({ left: -this.gutter, right: -this.gutter })
    .height(filesSectionHeightVp(this.wide, this.collapsed, this.showClips))
    // The tiles fold away inside it rather than spilling over the cards.
    .clip(true)
  }
}

// "Files & media", how many, and a chevron: the row folds the tiles away and
// brings them back. The chevron points right while they show (the designs'
// look) and turns down while they are folded away.
@Component
export struct FilesSectionHeader {
  @StorageProp(REDUCE_MOTION_KEY) reduceMotion: boolean = false;
  @Prop count: number = 0;
  @Prop collapsed: boolean = false;
  @Prop wide: boolean = false;
  onToggle: () => void = () => {
  };

  build() {
    Row({ space: 8 }) {
      Text($r('app.string.synced_files_media'))
        .fontSize(this.wide ? 16 : 15)
        .fontWeight(600)
        .fontColor($r('sys.color.font_primary'))
        .maxLines(1)
        .layoutWeight(1)
      Row({ space: 2 }) {
        Text(String(this.count))
          .fontSize(this.wide ? 14 : 13)
          .fontColor($r('sys.color.font_secondary'))
          .fontFeature('"tnum" 1')
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(14)
          .fontColor([$r('sys.color.font_secondary')])
          .rotate({ angle: this.collapsed ? 90 : 0 })
          .animation(spring(this.reduceMotion))
      }
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(STRIP_HEADER_VP)
    .alignItems(VerticalAlign.Center)
    .accessibilityGroup(true)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityChecked(!this.collapsed)
    .onClick(() => {
      this.onToggle();
    })
  }
}

// "Clips" and how many, over the cards, when the strip is above them.
@Component
export struct ClipsHeading {
  @Prop count: number = 0;
  @Prop wide: boolean = false;

  build() {
    Row({ space: 8 }) {
      Text($r('app.string.synced_clips'))
        .fontSize(this.wide ? 16 : 15)
        .fontWeight(600)
        .fontColor($r('sys.color.font_primary'))
        .maxLines(1)
        .layoutWeight(1)
      Text(String(this.count))
        .fontSize(this.wide ? 14 : 13)
        .fontColor($r('sys.color.font_secondary'))
        .fontFeature('"tnum" 1')
    }
    .width('100%')
    .height(CLIPS_HEADING_VP)
    .alignItems(VerticalAlign.Bottom)
  }
}

// The device a picture came from, over the bottom-left of a wide tile.
@Component
export struct StripSourceLabel {
  @Prop label: string = '';

  build() {
    Text(this.label)
      .fontSize(11)
      .fontWeight(FontWeight.Medium)
      .fontColor(Color.White)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .textShadow({ radius: 6, color: 'rgba(0,0,0,0.45)', offsetX: 0, offsetY: 1 })
      .padding({ left: 10, right: 10, bottom: 8 })
  }
}

// A file tile's face, in the grid file card's language: the accent tile with
// the kind of file's glyph at the top, then the name on one line and the
// extension and size under it. While the file is arriving the caller's
// transfer bar takes the size line's place (the trailing closure).
@Component
export struct StripFileFace {
  @Prop glyph: Resource = $r('app.media.ic_chip_file');
  @Prop glyphFill: ResourceColor = Color.Transparent;
  @Prop name: ResourceStr = '';
  @Prop detail: string = '';
  @Prop wide: boolean = false;
  @BuilderParam bottom: () => void = this.detailLine;

  @Builder
  detailLine() {
    Text(this.detail)
      .fontSize(this.wide ? 12 : 10)
      .fontColor($r('sys.color.font_secondary'))
      .fontFeature('"tnum" 1')
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
  }

  private glyphTileVp(): number {
    return this.wide ? 40 : 28;
  }

  build() {
    Column() {
      Stack() {
        Image(this.glyph)
          .width(this.glyphTileVp() * 0.52)
          .height(this.glyphTileVp() * 0.52)
      }
      .width(this.glyphTileVp())
      .height(this.glyphTileVp())
      .backgroundColor(this.glyphFill)
      .borderRadius(this.glyphTileVp() / 3.2)

      Blank()

      Column({ space: 2 }) {
        Text(this.name)
          .fontSize(this.wide ? 13 : 11)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.font_primary'))
          .maxLines(this.wide ? 2 : 1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .wordBreak(WordBreak.BREAK_WORD)
          .width('100%')
        this.bottom()
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .padding(this.wide ? 14 : 10)
    .alignItems(HorizontalAlign.Start)
  }
}
