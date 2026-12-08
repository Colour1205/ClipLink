// The Synced page's "Files & media" strip: which items it holds, how big it
// is, and the WaterFlow sections that put it above the grid's cards. Plain
// code with no ArkUI in it, so entry/src/test can run it.
//
// Pictures and files live in the strip at the top of the list; the cards
// below it are the text items only.

// What the split needs to know of an item.
export interface Typed {
  type: string;
}

// Whether an item of this type goes in the strip (a picture or a file) rather
// than among the cards (text, links, keys).
export function inFilesStrip(type: string): boolean {
  return type === 'image' || type === 'file';
}

// An item that may belong to a batch's group (see stack/SyncedRows).
export interface TypedMember extends Typed {
  groupId: string;
}

// The groups that have a picture or a file in `items`. Such a group's announced
// size counts the strip's members too, so the cards must not stack on it.
export function stripGroupIds<T extends TypedMember>(items: T[]): Set<string> {
  const groups: Set<string> = new Set<string>();
  for (const item of items) {
    if (item.groupId !== '' && inFilesStrip(item.type)) groups.add(item.groupId);
  }
  return groups;
}

export class FilesSplit<T> {
  // The strip's items, in list order.
  media: T[];
  // The cards' items, in list order.
  clips: T[];

  constructor(media: T[], clips: T[]) {
    this.media = media;
    this.clips = clips;
  }
}

// The list in two, each in the order it came in.
export function splitFilesAndClips<T extends Typed>(items: T[]): FilesSplit<T> {
  const media: T[] = [];
  const clips: T[] = [];
  for (const item of items) {
    if (inFilesStrip(item.type)) media.push(item); else clips.push(item);
  }
  return new FilesSplit<T>(media, clips);
}

// The split kept for the list it was last asked about (by identity): both
// halves stay the same arrays until that list changes, so whatever is cached
// on them (the cards' rows) stays cached too. `foldMedia` runs once per new
// list on the strip's half (the page drops twins there, as the rows do).
export class FilesSplitMemo<T extends Typed> {
  private source: T[] | null = null;
  private result: FilesSplit<T> = new FilesSplit<T>([], []);

  split(items: T[], foldMedia: (media: T[]) => T[]): FilesSplit<T> {
    if (items !== this.source) {
      this.source = items;
      const split: FilesSplit<T> = splitFilesAndClips<T>(items);
      this.result = new FilesSplit<T>(foldMedia(split.media), split.clips);
    }
    return this.result;
  }
}

// ---- sizes (vp) ----

// A tile is square: this size on a phone or a medium window, taller beside the
// wide window's sidebar.
// 120 on a phone: at 96 a file's name fit one cut-off line and its glyph was
// too small to tell the kind of file (SGT-AL10).
export const STRIP_TILE_VP: number = 120;
export const STRIP_TILE_WIDE_VP: number = 148;
// The header row ("Files & media", count, chevron) and the "Clips" heading.
export const STRIP_HEADER_VP: number = 40;
export const CLIPS_HEADING_VP: number = 36;
// Room above and below the tiles, so a pressed or selected tile is not cut.
export const STRIP_TILES_PAD_VP: number = 3;

export function stripTileVp(wide: boolean): number {
  return wide ? STRIP_TILE_WIDE_VP : STRIP_TILE_VP;
}

export function stripTileRadiusVp(wide: boolean): number {
  return wide ? 20 : 18;
}

export function stripGapVp(wide: boolean): number {
  return wide ? 10 : 8;
}

// The whole section's height: fixed for a layout, so the cards under it never
// move while tiles come and go. Changes only when the tiles are folded away
// (by the user) or the "Clips" heading comes or goes.
export function filesSectionHeightVp(wide: boolean, collapsed: boolean, clipsHeading: boolean): number {
  const tiles: number = collapsed ? 0 : stripTileVp(wide) + 2 * STRIP_TILES_PAD_VP;
  return STRIP_HEADER_VP + tiles + (clipsHeading ? CLIPS_HEADING_VP : 0);
}

// ---- WaterFlow sections ----

// One WaterFlow section: how many FlowItems it holds and in how many columns.
export interface FlowSectionPlan {
  itemsCount: number;
  crossCount: number;
}

// The grid's sections: the strip as one full-width item when it shows, then the
// cards in `columns` columns. A section never holds 0 items (the OS lays such
// a section out wrongly), so an empty part has no section at all. The counts
// always add up to the FlowItems the grid draws.
export function flowSectionPlan(strip: boolean, cardCount: number, columns: number): FlowSectionPlan[] {
  const plan: FlowSectionPlan[] = [];
  if (strip) plan.push({ itemsCount: 1, crossCount: 1 });
  if (cardCount > 0) plan.push({ itemsCount: cardCount, crossCount: Math.max(1, columns) });
  return plan;
}

// The indexes whose section must be written again to go from `from` to `to`
// (none when they are the same), when both have as many sections; null when
// the number of sections differs (then all of them are replaced at once).
export function changedSections(from: FlowSectionPlan[], to: FlowSectionPlan[]): number[] | null {
  if (from.length !== to.length) return null;
  const changed: number[] = [];
  for (let i = 0; i < to.length; i++) {
    if (from[i].itemsCount !== to[i].itemsCount || from[i].crossCount !== to[i].crossCount) changed.push(i);
  }
  return changed;
}
