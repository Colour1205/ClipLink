import { describe, it, expect } from '@ohos/hypium';
import {
  BatchGroupTracker, BatchMember, BatchPlan, StackMotion, StackRow, buildRows, dissolveGroup, dragProgress, hiddenCount, layerCount,
  placeBatch, placeQuiet, reachedCommit, revealAnimates, settleGroup, shouldCollapse, shouldExpand, startInsetFraction, startPeekVp, staggerDelayMs
} from '../main/ets/stack/SyncedRows';

// A list item as grouping sees it. `minute` is its time (later is newer).
class Item implements BatchMember {
  id: string;
  groupId: string;
  blockId: string;
  stamp: string;
  expected: number;

  constructor(id: string, minute: number, groupId: string = '', expected: number = 0) {
    this.id = id;
    this.groupId = groupId;
    this.blockId = groupId;
    this.stamp = `2026-01-01T10:${minute < 10 ? '0' : ''}${minute}:00.0000000Z`;
    this.expected = expected;
  }
}

function retag(item: Item, groupId: string, expected: number): Item {
  const copy: Item = new Item(item.id, 0, groupId, expected);
  copy.blockId = item.blockId; // a block outlives its group
  copy.stamp = item.stamp;
  return copy;
}

function ids(items: Item[]): string {
  return items.map((i: Item) => i.id).join(',');
}

// Rows as text: a plain card is its id, a stack is "front[+hidden]".
function rows(items: Item[]): string {
  return buildRows<Item>(items).map((r: StackRow<Item>) => (r.groupId === '' ? r.front.id : `${r.front.id}[+${hiddenCount(r)}]`)).join(' ');
}

export default function syncedRowsTest() {
  describe('SyncedRows', () => {
    it('anAnnouncedSizeThatIsNotTrustedStacksOnlyFromMembersHere', 0, () => {
      const front: Item[] = [new Item('t', 50, 'g', 5), new Item('p', 40)];
      expect(rows(front)).assertEqual('t[+4] p');
      const shown: string = buildRows<Item>(front, (groupId: string): boolean => groupId !== 'g')
        .map((r: StackRow<Item>) => (r.groupId === '' ? r.front.id : `${r.front.id}[+${hiddenCount(r)}]`)).join(' ');
      expect(shown).assertEqual('t p');
    });

    it('aBatchOfTwoOrMoreMakesAGroupFewerDoNot', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      expect(groups.next(0)).assertEqual('');
      expect(groups.next(1)).assertEqual('');
      expect(groups.next(2) !== '').assertTrue();
      expect(groups.next(14) !== '').assertTrue();
    });

    it('twoBatchesMakeTwoGroups', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      expect(groups.next(3) !== groups.next(3)).assertTrue();
    });

    it('aBatchGoesToTheTopAsOneBlockNewestFirstAndTheRestKeepTheirOrder', 0, () => {
      const list: Item[] = [new Item('p', 50), new Item('q', 40), new Item('r', 10)];
      const fresh: Item[] = [new Item('a', 20, 'g'), new Item('b', 45, 'g'), new Item('c', 30, 'g')];
      const placed: Item[] = placeBatch<Item>(list, fresh, 50);
      // b (the front of the stack) is on top, c and a directly below it
      // whatever the time says about p and q, and p, q, r keep their order.
      expect(ids(placed)).assertEqual('b,c,a,p,q,r');
      expect(rows(placed)).assertEqual('b[+2] p q r');
    });

    it('anItemOlderThanWhatIsListedIsNotBuried', 0, () => {
      const list: Item[] = [new Item('local', 90), new Item('older', 50)];
      expect(ids(placeBatch<Item>(list, [new Item('x', 5)], 50))).assertEqual('x,local,older');
      expect(ids(placeBatch<Item>(list, [new Item('x', 5, 'g'), new Item('y', 6, 'g')], 50))).assertEqual('y,x,local,older');
    });

    it('anOpenedStackKeepsItsItemsTogetherRightBelowTheFrontCard', 0, () => {
      // The front is older than the live item and the old ones below: it is
      // still on top, and so are its members once the stack is opened.
      const list: Item[] = [new Item('live', 90), new Item('old', 50)];
      const placed: Item[] = placeBatch<Item>(list, [new Item('c', 20, 'g'), new Item('b', 10, 'g'), new Item('a', 15, 'g')], 50);
      expect(ids(placed)).assertEqual('c,a,b,live,old');
      const opened: Item[] = dissolveGroup<Item>(placed, 'g', retag);
      expect(rows(opened)).assertEqual('c a b live old');
      expect(ids(opened)).assertEqual('c,a,b,live,old');
    });

    it('aLaterBlockOrLiveItemGoesAboveAnEarlierBlock', 0, () => {
      let items: Item[] = placeBatch<Item>([new Item('old', 5)], [new Item('b', 20, 'g1'), new Item('a', 10, 'g1')], 50);
      items = placeBatch<Item>(items, [new Item('d', 3, 'g2'), new Item('c', 2, 'g2')], 50);
      expect(ids(items)).assertEqual('d,c,b,a,old');
      // A live item is a block of one: on top, whatever its time.
      items = placeBatch<Item>(items, [new Item('live', 1)], 50);
      expect(ids(items)).assertEqual('live,d,c,b,a,old');
    });

    it('membersThatArriveLaterJoinTheBlockNewestFirstEvenAfterItWasOpened', 0, () => {
      let items: Item[] = placeBatch<Item>([new Item('old', 5)], [new Item('f', 40, 'g', 4), new Item('d', 30, 'g')], 50);
      items = placeBatch<Item>(items, [new Item('live', 99)], 50);
      items = dissolveGroup<Item>(items, 'g', retag);
      // The rest of the sync comes after the stack was opened: they are not in
      // the group any more, but they are in the block.
      const rest: Item[] = [new Item('a', 10), new Item('e', 35), new Item('b', 20)];
      for (const item of rest) item.blockId = 'g';
      items = placeBatch<Item>(items, rest, 50);
      expect(ids(items)).assertEqual('live,f,e,d,b,a,old');
    });

    it('theBatchAfterAHeadJoinsItsGroupByTimeBelowTheFront', 0, () => {
      // A newer live item came in above the head's stack meanwhile.
      const list: Item[] = [new Item('live', 99), new Item('n', 9, 'g', 4), new Item('z', 1)];
      const placed: Item[] = placeBatch<Item>(list, [new Item('a', 3, 'g'), new Item('c', 7, 'g'), new Item('b', 5, 'g')], 50);
      expect(ids(placed)).assertEqual('live,n,c,b,a,z');
      expect(rows(settleGroup<Item>(placed, 'g', retag))).assertEqual('live n[+3] z');
    });

    it('theFrontCardIsTheNewestMemberWhateverTheBatchOrder', 0, () => {
      const placedOldestFirst: Item[] = placeBatch<Item>([], [new Item('a', 1, 'g'), new Item('b', 2, 'g'), new Item('c', 3, 'g')], 50);
      const placedNewestFirst: Item[] = placeBatch<Item>([], [new Item('c', 3, 'g'), new Item('b', 2, 'g'), new Item('a', 1, 'g')], 50);
      expect(rows(placedOldestFirst)).assertEqual('c[+2]');
      expect(rows(placedNewestFirst)).assertEqual('c[+2]');
      expect(buildRows<Item>(placedOldestFirst)[0].memberIds.join(',')).assertEqual('c,b,a');
    });

    it('anItemAlreadyListedIsReplacedNotRepeated', 0, () => {
      const placed: Item[] = placeBatch<Item>([new Item('a', 1), new Item('z', 9)], [new Item('a', 1, 'g'), new Item('b', 2, 'g')], 50);
      expect(ids(placed)).assertEqual('b,a,z');
    });

    it('theListKeepsAtMostTheCap', 0, () => {
      const list: Item[] = [new Item('p', 50), new Item('q', 40), new Item('r', 10)];
      expect(ids(placeBatch<Item>(list, [new Item('n', 60, 'g'), new Item('m', 55, 'g')], 4))).assertEqual('n,m,p,q');
    });

    it('oneItemOfAGroupIsJustACard', 0, () => {
      expect(rows([new Item('a', 2, 'g'), new Item('b', 1)])).assertEqual('a b');
    });

    it('deletingTheFrontMakesTheNextNewestTheFront', 0, () => {
      const items: Item[] = [new Item('c', 3, 'g'), new Item('b', 2, 'g'), new Item('a', 1, 'g'), new Item('z', 0)];
      expect(rows(items)).assertEqual('c[+2] z');
      const withoutFront: Item[] = items.filter((i: Item) => i.id !== 'c');
      expect(rows(withoutFront)).assertEqual('b[+1] z');
      expect(buildRows<Item>(withoutFront)[0].front.id).assertEqual('b');
    });

    it('aPeersDeleteTakesItemsOutOfAStackLikeALocalOne', 0, () => {
      const items: Item[] = [new Item('d', 4, 'g'), new Item('c', 3, 'g'), new Item('b', 2, 'g'), new Item('a', 1, 'g'), new Item('z', 0)];
      const gone: Set<string> = new Set<string>(['d', 'b', 'never-listed']);
      const rest: Item[] = items.filter((i: Item) => !gone.has(i.id));
      // The front went: the next newest is the front, and the stack shrank.
      expect(rows(rest)).assertEqual('c[+1] z');
      expect(rows(rest.filter((i: Item) => i.id !== 'a'))).assertEqual('c z'); // one left: a card
    });

    it('anOpenedBlockStaysTogetherWhenMembersAreDeleted', 0, () => {
      const placed: Item[] = placeBatch<Item>([new Item('old', 1)], [new Item('c', 30, 'g'), new Item('b', 20, 'g'), new Item('a', 10, 'g')], 50);
      const opened: Item[] = dissolveGroup<Item>(placed, 'g', retag);
      const rest: Item[] = opened.filter((i: Item) => i.id !== 'b');
      expect(ids(rest)).assertEqual('c,a,old');
      // A member that arrives later still joins the block that is left.
      const later: Item = new Item('x', 25);
      later.blockId = 'g';
      expect(ids(placeBatch<Item>(rest, [later], 50))).assertEqual('c,x,a,old');
    });

    it('oneMemberLeftBecomesANormalCardAndNoneLeftIsGone', 0, () => {
      const items: Item[] = [new Item('c', 3, 'g'), new Item('b', 2, 'g'), new Item('a', 1, 'g')];
      expect(rows(items.filter((i: Item) => i.id !== 'c' && i.id !== 'b'))).assertEqual('a');
      expect(rows(items.filter((i: Item) => i.groupId !== 'g'))).assertEqual('');
    });

    it('trimmingTheListShrinksTheGroup', 0, () => {
      const items: Item[] = [new Item('d', 4, 'g'), new Item('c', 3, 'g'), new Item('b', 2, 'g'), new Item('a', 1, 'g')];
      expect(rows(items)).assertEqual('d[+3]');
      expect(rows(items.slice(0, 3))).assertEqual('d[+2]');
      expect(rows(items.slice(0, 2))).assertEqual('d[+1]');
      expect(rows(items.slice(0, 1))).assertEqual('d');
    });

    it('twoGroupsAreTwoStacksEachWhereItsNewestIs', 0, () => {
      const items: Item[] = [new Item('b2', 9, 'g2'), new Item('a2', 8, 'g1'), new Item('b1', 7, 'g2'), new Item('a1', 6, 'g1')];
      expect(rows(items)).assertEqual('b2[+1] a2[+1]');
    });

    it('layersAreTwoAtMostAndOneForAGroupOfTwo', 0, () => {
      const two: StackRow<Item> = buildRows<Item>([new Item('b', 2, 'g'), new Item('a', 1, 'g')])[0];
      const five: StackRow<Item> = buildRows<Item>([new Item('e', 5, 'g'), new Item('d', 4, 'g'), new Item('c', 3, 'g'),
        new Item('b', 2, 'g'), new Item('a', 1, 'g')])[0];
      expect(layerCount(two)).assertEqual(1);
      expect(layerCount(five)).assertEqual(2);
      expect(hiddenCount(five)).assertEqual(4);
    });

    it('openingAGroupMakesItsItemsOrdinaryCardsForGood', 0, () => {
      const items: Item[] = [new Item('b', 2, 'g'), new Item('a', 1, 'g'), new Item('z', 0)];
      const opened: Item[] = dissolveGroup<Item>(items, 'g', retag);
      expect(rows(opened)).assertEqual('b a z');
      expect(ids(opened)).assertEqual('b,a,z'); // order unchanged
    });

    it('clearingTheListLeavesNoRows', 0, () => {
      expect(buildRows<Item>([]).length).assertEqual(0);
    });

    it('aHeadMakesAProvisionalGroupWithTheBadgeFromExpectedSize', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      const gid: string = groups.headArrived('peer', 6, 'n');
      expect(gid !== '').assertTrue();
      // Only the newest item is there, but the stack already counts 5 behind it.
      const items: Item[] = [new Item('n', 9, gid, 6), new Item('old', 1)];
      expect(rows(items)).assertEqual('n[+5] old');
      expect(layerCount(buildRows<Item>(items)[0])).assertEqual(2);
    });

    it('aHeadExpectingFewerThanTwoMakesNoGroup', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      expect(groups.headArrived('peer', 0, 'n')).assertEqual('');
      expect(groups.headArrived('peer', 1, 'n')).assertEqual('');
      expect(groups.headArrived('peer', 2, 'n') !== '').assertTrue();
    });

    it('theBatchAfterAHeadJoinsTheSameGroup', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      const gid: string = groups.headArrived('peer', 4, 'n');
      const plan: BatchPlan = groups.batchArrived('peer', 3); // the 3 others
      expect(plan.groupId).assertEqual(gid);
      expect(plan.settleId).assertEqual(gid);
      let items: Item[] = [new Item('n', 9, gid, 4)];
      items = placeBatch<Item>(items, [new Item('c', 7, plan.groupId), new Item('b', 5, plan.groupId), new Item('a', 3, plan.groupId)], 50);
      items = settleGroup<Item>(items, plan.settleId, retag);
      // The same group, the same front card, the same count: nothing for the
      // badge to flash through.
      expect(rows(items)).assertEqual('n[+3]');
      expect(items[0].expected).assertEqual(0);
    });

    it('theBatchAfterAHeadWithOneMoreItemKeepsTwoInTheGroup', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      const gid: string = groups.headArrived('peer', 5, 'n');
      const plan: BatchPlan = groups.batchArrived('peer', 1); // the rest were trimmed or known
      expect(plan.groupId).assertEqual(gid);
      const items: Item[] = settleGroup<Item>(placeBatch<Item>([new Item('n', 9, gid, 5)], [new Item('a', 3, gid)], 50), gid, retag);
      expect(rows(items)).assertEqual('n[+1]');
    });

    it('aBatchThatAddsNothingDissolvesTheProvisionalGroup', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      const gid: string = groups.headArrived('peer', 3, 'n');
      const plan: BatchPlan = groups.batchArrived('peer', 0);
      expect(plan.groupId).assertEqual('');
      expect(plan.settleId).assertEqual(gid);
      expect(rows(settleGroup<Item>([new Item('n', 9, gid, 3), new Item('z', 1)], gid, retag))).assertEqual('n z');
    });

    it('aConnectionClosedBeforeTheBatchSettlesTheGroup', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      const gid: string = groups.headArrived('peer', 3, 'n');
      expect(groups.headSettled('peer')).assertEqual(gid);
      expect(groups.headSettled('peer')).assertEqual(''); // only once
      // With only the newest item there, it is a normal card and no badge.
      expect(rows(settleGroup<Item>([new Item('n', 9, gid, 3)], gid, retag))).assertEqual('n');
    });

    it('aProvisionalGroupOpenedBeforeTheBatchMakesTheRestOrdinaryCards', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      const gid: string = groups.headArrived('peer', 4, 'n');
      groups.opened(gid);
      const plan: BatchPlan = groups.batchArrived('peer', 3);
      expect(plan.groupId).assertEqual('');
      expect(plan.settleId).assertEqual('');
      expect(groups.headSettled('peer')).assertEqual('');
    });

    it('noHeadMeansTheBatchMakesItsOwnGroupAsBefore', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      const plan: BatchPlan = groups.batchArrived('peer', 3);
      expect(plan.groupId !== '').assertTrue();
      expect(plan.settleId).assertEqual('');
      expect(groups.batchArrived('peer', 1).groupId).assertEqual('');
    });

    it('headsOfTwoPeersDoNotMixTheirGroups', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      const g1: string = groups.headArrived('one', 3, 'n1');
      const g2: string = groups.headArrived('two', 3, 'n2');
      expect(g1 !== g2).assertTrue();
      expect(groups.batchArrived('two', 2).groupId).assertEqual(g2);
      expect(groups.batchArrived('one', 2).groupId).assertEqual(g1);
    });

    it('aSyncFrontMakesAGroupCountingEverythingAskedFor', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      const plan: BatchPlan = groups.frontArrived('link', 5, 'c', 1, false);
      expect(plan.groupId !== '').assertTrue();
      expect(plan.blockId).assertEqual(plan.groupId);
      expect(plan.settleId).assertEqual('');
      const items: Item[] = [new Item('c', 9, plan.groupId, 5), new Item('old', 1)];
      expect(rows(items)).assertEqual('c[+4] old');
    });

    it('theNextAnswersJoinTheSyncGroupAndTheLastOneSettlesIt', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      const first: BatchPlan = groups.frontArrived('link', 4, 'c', 1, false);
      const second: BatchPlan = groups.answerArrived('link', 2, false);
      expect(second.groupId).assertEqual(first.groupId);
      expect(second.settleId).assertEqual('');
      const third: BatchPlan = groups.answerArrived('link', 1, true);
      expect(third.groupId).assertEqual(first.groupId);
      expect(third.settleId).assertEqual(first.groupId);
      let items: Item[] = [new Item('c', 9, first.groupId, 4)];
      items = placeBatch<Item>(items, [new Item('b', 8, second.groupId), new Item('a', 7, second.groupId)], 50);
      items = placeBatch<Item>(items, [new Item('z', 3, third.groupId)], 50);
      items = settleGroup<Item>(items, third.settleId, retag);
      expect(rows(items)).assertEqual('c[+3]');
      expect(ids(items)).assertEqual('c,b,a,z');
    });

    it('everyAnswerOfOneHeadJoinsOneStackHoweverManyRequestsItTook', 0, () => {
      // A full sync: the front alone, then five requests of at most 20 keys.
      const groups: BatchGroupTracker = new BatchGroupTracker();
      const front: BatchPlan = groups.frontArrived('link', 100, 'n99', 1, false);
      let items: Item[] = [new Item('mine', 0)];
      const frontItem: Item = new Item('n99', 0, front.groupId, 100);
      frontItem.stamp = `2026-01-01T11:00:00.0000000Z`;
      items = placeBatch<Item>(items, [frontItem], 100);
      const sizes: number[] = [20, 20, 20, 20, 19];
      let next: number = 98;
      let settleId: string = '';
      for (let r = 0; r < sizes.length; r++) {
        const plan: BatchPlan = groups.answerArrived('link', sizes[r], r === sizes.length - 1);
        expect(plan.groupId).assertEqual(front.groupId);
        expect(plan.blockId).assertEqual(front.groupId);
        const fresh: Item[] = [];
        for (let k = 0; k < sizes[r]; k++, next--) {
          const item: Item = new Item(`n${next}`, 0, plan.groupId);
          const minute: number = Math.floor(next / 2); // 30 s apart, older as `next` goes down
          item.stamp = `2026-01-01T10:${minute < 10 ? '0' : ''}${minute}:${next % 2 === 0 ? '00' : '30'}.0000000Z`;
          fresh.push(item);
        }
        items = placeBatch<Item>(items, fresh, 100);
        settleId = plan.settleId;
        // Until the last answer the stack counts everything asked for.
        if (r < sizes.length - 1) expect(rows(items)).assertEqual('n99[+99] mine');
      }
      expect(settleId).assertEqual(front.groupId);
      items = settleGroup<Item>(items, settleId, retag);
      // One stack of the 100 items, the card copied here pushed out by the cap.
      expect(rows(items)).assertEqual('n99[+99]');
      expect(items.length).assertEqual(100);
      expect(groups.headSettled('link')).assertEqual(''); // nothing is left waiting
    });

    it('aSyncWhoseLastRequestBringsNothingStillSettlesItsOneStack', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      const front: BatchPlan = groups.frontArrived('link', 41, 'c', 1, false);
      const second: BatchPlan = groups.answerArrived('link', 20, false);
      expect(second.groupId).assertEqual(front.groupId);
      // The last request's answer added nothing: HistorySync settles the link.
      expect(groups.headSettled('link')).assertEqual(front.groupId);
    });

    it('aSyncWhoseOnlyAnswerIsTheFrontSettlesAtOnceAndOneItemIsACard', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      const plan: BatchPlan = groups.frontArrived('link', 3, 'c', 1, true);
      expect(plan.settleId).assertEqual(plan.groupId);
      const items: Item[] = settleGroup<Item>([new Item('c', 9, plan.groupId, 3)], plan.settleId, retag);
      expect(rows(items)).assertEqual('c');
      expect(groups.headSettled('link')).assertEqual(''); // nothing is left waiting
    });

    it('aSyncOfOneItemIsJustACard', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      const plan: BatchPlan = groups.frontArrived('link', 1, 'c', 1, true);
      expect(plan.groupId).assertEqual('');
      expect(plan.blockId).assertEqual('');
    });

    it('aSyncStopsWaitingWhenItsConnectionIsSettled', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      const plan: BatchPlan = groups.frontArrived('link', 4, 'c', 1, false);
      expect(groups.headSettled('link')).assertEqual(plan.groupId);
      // The answer that still comes finds no group: a block of its own, if it
      // is enough for one.
      expect(groups.answerArrived('link', 1, true).groupId).assertEqual('');
    });

    it('answersAfterTheGroupWasOpenedStayInItsBlockButNotInTheGroup', 0, () => {
      const groups: BatchGroupTracker = new BatchGroupTracker();
      const plan: BatchPlan = groups.frontArrived('link', 4, 'c', 1, false);
      groups.opened(plan.groupId);
      const next: BatchPlan = groups.answerArrived('link', 3, true);
      expect(next.groupId).assertEqual('');
      expect(next.blockId).assertEqual(plan.blockId);
      expect(next.settleId).assertEqual('');
    });

    it('quietItemsGoByTimeBelowTheBlocksAndTheNewerCardsAndMakeNoBlock', 0, () => {
      // A block (its front is older than the cards below it), then the timeline.
      const list: Item[] = [new Item('live', 50), new Item('front', 10, 'g1'), new Item('member', 9, 'g1'), new Item('mid', 30), new Item('old', 5)];
      const placed: Item[] = placeQuiet<Item>(list, [new Item('q-new', 40), new Item('q-mid', 20), new Item('q-old', 1)], 50);
      expect(ids(placed)).assertEqual('live,front,member,q-new,mid,q-mid,old,q-old');
      expect(placed.filter((i: Item) => i.id.startsWith('q-') && (i.groupId !== '' || i.blockId !== '')).length).assertEqual(0);
    });

    it('quietItemsReplaceTheSameIdAndRespectTheCap', 0, () => {
      const list: Item[] = [new Item('a', 30), new Item('b', 20), new Item('c', 10)];
      const placed: Item[] = placeQuiet<Item>(list, [new Item('b', 20), new Item('z', 25)], 3);
      expect(ids(placed)).assertEqual('a,z,b');
    });

    it('theStretchIsARubberBandThatNeverReachesOpen', 0, () => {
      expect(dragProgress(-20)).assertEqual(0);
      expect(dragProgress(0)).assertEqual(0);
      expect(dragProgress(StackMotion.RUBBER_SOFTNESS_VP)).assertEqual(StackMotion.RUBBER_REACH / 2); // half way at the softness
      expect(dragProgress(500) < StackMotion.RUBBER_REACH).assertTrue();
      expect(StackMotion.RUBBER_REACH < 1).assertTrue();
    });

    it('theStretchGivesLessForEveryExtraVpOfPull', 0, () => {
      let last: number = 0;
      let lastStep: number = Infinity;
      for (let t = 10; t <= 200; t += 10) {
        const now: number = dragProgress(t);
        const step: number = now - last;
        expect(step > 0).assertTrue(); // always follows the finger
        expect(step < lastStep).assertTrue(); // but harder and harder
        last = now;
        lastStep = step;
      }
    });

    it('theCardsPopOutAtTheCommitPointWithoutLiftingTheFinger', 0, () => {
      expect(reachedCommit(StackMotion.COMMIT_DRAG_VP - 1)).assertFalse();
      expect(reachedCommit(StackMotion.COMMIT_DRAG_VP)).assertTrue();
      expect(reachedCommit(StackMotion.COMMIT_DRAG_VP + 100)).assertTrue();
    });

    it('popUpCardsGoBackWhenTheFingerComesBackAboveTheReleasePoint', 0, () => {
      expect(StackMotion.RELEASE_DRAG_VP < StackMotion.COMMIT_DRAG_VP).assertTrue(); // a gap, so it does not flicker
      expect(shouldCollapse(StackMotion.RELEASE_DRAG_VP)).assertFalse();
      expect(shouldCollapse(StackMotion.RELEASE_DRAG_VP - 1)).assertTrue();
      expect(shouldCollapse(StackMotion.COMMIT_DRAG_VP)).assertFalse();
    });

    it('releaseOpensAtTheCommitPointOrOnAFastSwipe', 0, () => {
      expect(shouldExpand(StackMotion.COMMIT_DRAG_VP - 1, 0)).assertFalse();
      expect(shouldExpand(StackMotion.COMMIT_DRAG_VP, 0)).assertTrue();
      expect(shouldExpand(10, 700)).assertTrue(); // a fast swipe down opens it whatever the distance
      expect(shouldExpand(10, 699)).assertFalse();
      expect(shouldExpand(StackMotion.COMMIT_DRAG_VP + 50, -700)).assertFalse(); // a fast swipe back up closes it
    });

    it('aRevealedCardStartsWhereItsLayerWas', 0, () => {
      expect(startPeekVp(1, 0)).assertEqual(StackMotion.PEEK_VP);
      expect(startPeekVp(2, 0)).assertEqual(2 * StackMotion.PEEK_VP);
      expect(startPeekVp(7, 0)).assertEqual(2 * StackMotion.PEEK_VP); // past the layers drawn: the last layer
      expect(startPeekVp(1, 0.5)).assertEqual(StackMotion.PEEK_VP + 0.5 * StackMotion.SPREAD_VP); // a stretched stack
      expect(startPeekVp(1, -1)).assertEqual(StackMotion.PEEK_VP);
      expect(startInsetFraction(1, 240)).assertEqual(2 * StackMotion.LAYER_INSET_VP / 240);
      expect(startInsetFraction(3, 240)).assertEqual(startInsetFraction(2, 240));
      expect(startInsetFraction(2, 10)).assertEqual(0.4); // never shrinks a narrow card away
      expect(startInsetFraction(1, 0)).assertEqual(0);
    });

    it('theRevealStaggersBy30msAndCapsAt400msAndOnlyTenAnimate', 0, () => {
      expect(StackMotion.STAGGER_STEP_MS).assertEqual(30);
      expect(StackMotion.MAX_STAGGER_MS).assertEqual(400);
      expect(staggerDelayMs(1)).assertEqual(30);
      expect(staggerDelayMs(10)).assertEqual(300);
      expect(staggerDelayMs(40)).assertEqual(400);
      expect(revealAnimates(0)).assertFalse();
      expect(revealAnimates(1)).assertTrue();
      expect(revealAnimates(10)).assertTrue();
      expect(revealAnimates(11)).assertFalse();
      expect(StackMotion.HANDLE_HEIGHT_VP >= 44).assertTrue();
    });
  });
}
