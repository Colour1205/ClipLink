// The content of an icon + text button: a system symbol and a short label in
// one colour. Every button with words in it uses this, so none is text-only.
//
// One options object rather than positional parameters: ArkUI passes a
// @Builder's single object-literal argument by reference, so a label that
// follows state (Save / Saving...) updates in place.
export interface IconLabelOptions {
  icon: Resource;
  label: ResourceStr;
  color: ResourceColor;
}

@Builder
export function iconLabel(opts: IconLabelOptions) {
  Row({ space: 6 }) {
    SymbolGlyph(opts.icon)
      .fontSize(18)
      .fontColor([opts.color])
    Text(opts.label)
      .fontSize(14)
      .fontColor(opts.color)
      .maxLines(1)
  }
  .padding({ left: 16, right: 16 })
  .alignItems(VerticalAlign.Center)
}
