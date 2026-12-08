import { describe, it, expect } from '@ohos/hypium';
import {
  FilesSplit, FilesSplitMemo, FlowSectionPlan, changedSections, filesSectionHeightVp, flowSectionPlan, inFilesStrip,
  splitFilesAndClips, stripGroupIds, stripTileVp
} from '../main/ets/synced/FilesMedia';

class Item {
  id: string;
  type: string;

  constructor(id: string, type: string) {
    this.id = id;
    this.type = type;
  }
}

class Member {
  type: string;
  groupId: string;

  constructor(type: string, groupId: string) {
    this.type = type;
    this.groupId = groupId;
  }
}

function ids(items: Item[]): string {
  return items.map((i: Item) => i.id).join(',');
}

function counts(plan: FlowSectionPlan[]): string {
  return plan.map((p: FlowSectionPlan) => `${p.itemsCount}x${p.crossCount}`).join(',');
}

// The Synced page's "Files & media" strip: what it holds, its size, and the
// grid sections around it.
export default function filesMediaTest() {
  describe('FilesMedia', () => {
    it('findsTheGroupsThatHavePicturesOrFiles', 0, () => {
      const groups: Set<string> = stripGroupIds<Member>([
        new Member('text', 'a'), new Member('file', 'b'), new Member('image', 'c'), new Member('file', '')]);
      expect(Array.from(groups).sort().join(',')).assertEqual('b,c');
    });

    it('putsPicturesAndFilesInTheStripAndTheRestInTheCards', 0, () => {
      expect(inFilesStrip('image')).assertTrue();
      expect(inFilesStrip('file')).assertTrue();
      expect(inFilesStrip('text')).assertFalse();
      const split: FilesSplit<Item> = splitFilesAndClips<Item>([
        new Item('a', 'text'), new Item('b', 'image'), new Item('c', 'file'), new Item('d', 'text')]);
      expect(ids(split.media)).assertEqual('b,c');
      expect(ids(split.clips)).assertEqual('a,d');
    });

    it('keepsBothHalvesWhileTheListStaysTheSame', 0, () => {
      const memo: FilesSplitMemo<Item> = new FilesSplitMemo<Item>();
      const items: Item[] = [new Item('a', 'text'), new Item('b', 'image')];
      let folds: number = 0;
      const fold = (media: Item[]): Item[] => {
        folds++;
        return media;
      };
      const first: FilesSplit<Item> = memo.split(items, fold);
      const again: FilesSplit<Item> = memo.split(items, fold);
      expect(again.media === first.media).assertTrue();
      expect(again.clips === first.clips).assertTrue();
      expect(folds).assertEqual(1);
      const next: FilesSplit<Item> = memo.split(items.slice(), fold);
      expect(next.clips === first.clips).assertFalse();
      expect(folds).assertEqual(2);
    });

    it('foldsOnlyTheStripsHalf', 0, () => {
      const memo: FilesSplitMemo<Item> = new FilesSplitMemo<Item>();
      const split: FilesSplit<Item> = memo.split(
        [new Item('a', 'file'), new Item('b', 'text'), new Item('c', 'file')],
        (media: Item[]): Item[] => media.slice(0, 1));
      expect(ids(split.media)).assertEqual('a');
      expect(ids(split.clips)).assertEqual('b');
    });

    it('sizesTheTilesByLayout', 0, () => {
      expect(stripTileVp(false)).assertEqual(120);
      expect(stripTileVp(true)).assertEqual(148);
      expect(filesSectionHeightVp(false, false, true)).assertEqual(40 + 120 + 6 + 36);
      expect(filesSectionHeightVp(true, false, false)).assertEqual(40 + 148 + 6);
      expect(filesSectionHeightVp(false, true, false)).assertEqual(40);
    });

    it('plansTheStripAsOneFullWidthSectionAboveTheCards', 0, () => {
      expect(counts(flowSectionPlan(true, 5, 3))).assertEqual('1x1,5x3');
      expect(counts(flowSectionPlan(false, 5, 2))).assertEqual('5x2');
      // A section never holds no items.
      expect(counts(flowSectionPlan(true, 0, 2))).assertEqual('1x1');
      expect(flowSectionPlan(false, 0, 2).length).assertEqual(0);
      expect(counts(flowSectionPlan(false, 3, 0))).assertEqual('3x1');
    });

    it('rewritesOnlyTheSectionsThatChanged', 0, () => {
      const was: FlowSectionPlan[] = flowSectionPlan(true, 4, 2);
      expect((changedSections(was, flowSectionPlan(true, 4, 2)) as number[]).length).assertEqual(0);
      expect((changedSections(was, flowSectionPlan(true, 5, 2)) as number[]).join(',')).assertEqual('1');
      expect(changedSections(was, flowSectionPlan(false, 4, 2))).assertNull();
      expect(changedSections([], flowSectionPlan(true, 1, 2))).assertNull();
    });
  });
}
