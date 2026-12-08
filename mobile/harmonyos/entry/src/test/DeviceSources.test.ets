import { describe, it, expect } from '@ohos/hypium';
import {
  ALL_DEVICES, DeviceFilterMemo, DeviceSourcesMemo, DeviceTagged, KnownDevice, deviceSources, filterByDevice, offersChoice,
  resolveDeviceFilter
} from '../main/ets/synced/DeviceSources';
import { DeviceChoice, DeviceKind, sameChoices, sameIdSet } from '../main/ets/synced/DeviceChoiceModel';

class Clip implements DeviceTagged {
  id: string;
  deviceId: string;

  constructor(id: string, deviceId: string) {
    this.id = id;
    this.deviceId = deviceId;
  }
}

function paired(id: string, name: string | null = null): KnownDevice {
  return { id: id, name: name, trusted: true };
}

function ids(items: Clip[]): string[] {
  return items.map((c: Clip) => c.id);
}

// The devices the Synced page can be narrowed to, and the narrowed list.
export default function deviceSourcesTest() {
  describe('DeviceSources', () => {
    it('listsAllThenThisDeviceThenPairedAndListedDevices', 0, () => {
      const items: Clip[] = [new Clip('a', 'own'), new Clip('b', 'stranger'), new Clip('c', 'pc')];
      const sources: string[] = deviceSources<Clip>(items, 'own', [paired('pc', 'Desk PC'), paired('tab', 'Tablet')]);
      expect(sources.join(',')).assertEqual(',own,pc,tab,stranger');
    });

    it('leavesThisDeviceOutWhenItMadeNothing', 0, () => {
      const sources: string[] = deviceSources<Clip>([new Clip('a', 'pc')], 'own', [paired('pc')]);
      expect(sources.join(',')).assertEqual(',pc');
    });

    it('leavesAnUnpairedDeviceWithoutItemsOut', 0, () => {
      const known: KnownDevice[] = [{ id: 'gone', name: 'Old', trusted: false }, paired('pc')];
      expect(deviceSources<Clip>([], 'own', known).join(',')).assertEqual(',pc');
    });

    it('ordersPairedByNameNamedFirstThenById', 0, () => {
      const known: KnownDevice[] = [paired('z1'), paired('k2', 'beta'), paired('k1', 'Alpha'), paired('a9')];
      expect(deviceSources<Clip>([], 'own', known).join(',')).assertEqual(',k1,k2,a9,z1');
    });

    it('keepsItsOrderWhateverOrderTheItemsArriveIn', 0, () => {
      const known: KnownDevice[] = [paired('pc', 'PC'), paired('phone', 'Phone')];
      const first: string[] = deviceSources<Clip>([new Clip('1', 'phone'), new Clip('2', 'pc')], 'own', known);
      const later: string[] = deviceSources<Clip>([new Clip('2', 'pc'), new Clip('1', 'phone')], 'own', known);
      expect(first.join(',')).assertEqual(later.join(','));
    });

    it('listsADeviceOnceWhenItIsBothPairedAndListed', 0, () => {
      const items: Clip[] = [new Clip('1', 'pc'), new Clip('2', 'pc')];
      expect(deviceSources<Clip>(items, 'own', [paired('pc'), paired('pc')]).join(',')).assertEqual(',pc');
    });

    it('offersAChoiceOnlyWithTwoDevicesOrMore', 0, () => {
      expect(offersChoice([ALL_DEVICES])).assertFalse();
      expect(offersChoice([ALL_DEVICES, 'own'])).assertFalse();
      expect(offersChoice([ALL_DEVICES, 'own', 'pc'])).assertTrue();
    });

    it('fallsBackToAllWhenTheDeviceIsNoLongerASource', 0, () => {
      expect(resolveDeviceFilter('pc', [ALL_DEVICES, 'pc'])).assertEqual('pc');
      expect(resolveDeviceFilter('pc', [ALL_DEVICES, 'own'])).assertEqual(ALL_DEVICES);
      expect(resolveDeviceFilter(ALL_DEVICES, [ALL_DEVICES])).assertEqual(ALL_DEVICES);
    });

    it('filtersByDeviceKeepingTheOrder', 0, () => {
      const items: Clip[] = [new Clip('1', 'pc'), new Clip('2', 'own'), new Clip('3', 'pc')];
      expect(ids(filterByDevice<Clip>(items, 'pc')).join(',')).assertEqual('1,3');
      expect(filterByDevice<Clip>(items, ALL_DEVICES) === items).assertTrue();
    });

    it('memoHandsBackTheSameArrayUntilTheListOrFilterChanges', 0, () => {
      const memo: DeviceFilterMemo<Clip> = new DeviceFilterMemo<Clip>();
      const items: Clip[] = [new Clip('1', 'pc'), new Clip('2', 'own')];
      const first: Clip[] = memo.filter(items, 'pc');
      expect(memo.filter(items, 'pc') === first).assertTrue();
      const other: Clip[] = memo.filter(items, 'own');
      expect(other === first).assertFalse();
      expect(ids(other).join(',')).assertEqual('2');
      const next: Clip[] = items.slice();
      expect(memo.filter(next, 'own') === other).assertFalse();
      expect(memo.filter(next, ALL_DEVICES) === next).assertTrue();
    });

    it('sourcesMemoWorksItOutAgainOnlyWhenAnInputChanges', 0, () => {
      const memo: DeviceSourcesMemo<Clip, string> = new DeviceSourcesMemo<Clip, string>();
      let builds: number = 0;
      const toKnown = (source: string[]): KnownDevice[] => {
        builds++;
        return source.map((id: string) => paired(id));
      };
      const items: Clip[] = [new Clip('1', 'own')];
      const known: string[] = ['pc'];
      const first: string[] = memo.sources(items, 'own', known, toKnown);
      expect(memo.sources(items, 'own', known, toKnown) === first).assertTrue();
      expect(builds).assertEqual(1);
      memo.sources(items, 'own', ['pc', 'tab'], toKnown);
      expect(builds).assertEqual(2);
    });

    it('seesWhenChoicesOrOnlineIdsReallyChanged', 0, () => {
      const pc: DeviceChoice = { id: 'pc', label: 'PC', kind: DeviceKind.PEER };
      const all: DeviceChoice = { id: ALL_DEVICES, label: 'All', kind: DeviceKind.ALL };
      expect(sameChoices([all, pc], [all, { id: 'pc', label: 'PC', kind: DeviceKind.PEER }])).assertTrue();
      expect(sameChoices([all, pc], [all, { id: 'pc', label: 'Desk', kind: DeviceKind.PEER }])).assertFalse();
      expect(sameChoices([all, pc], [pc, all])).assertFalse();
      expect(sameChoices([all], [all, pc])).assertFalse();
      expect(sameIdSet(['a', 'b'], ['b', 'a'])).assertTrue();
      expect(sameIdSet(['a'], ['b'])).assertFalse();
      expect(sameIdSet(['a'], ['a', 'b'])).assertFalse();
    });
  });
}
