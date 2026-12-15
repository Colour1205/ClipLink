import { describe, it, expect } from '@ohos/hypium';
import {
  BIG_FILE_BYTES, BIG_FILES_CAP, HISTORY_100_CAP, LEGACY_HEAD_KEYS, NEW_PEER, PeerTraits, entriesFor, isBigFile, isBigFileEntry,
  newestTimeOf, offerable, traitsOf
} from '../main/ets/networking/PeerCaps';
import { FloorsBackend, HistoryFloors, floorsJson, parseFloors } from '../main/ets/identity/HistoryFloors';
import { InstallTraces, isExistingInstall, notifyReceivedAtFirstRun } from '../main/ets/identity/InstallAge';
import { unixMillis } from '../main/ets/networking/SyncProtocol';
import { ClipboardEntry } from '../main/ets/crypto/Signing';

function text(signature: string, minute: number): ClipboardEntry {
  const mm: string = minute < 10 ? `0${minute}` : `${minute}`;
  return { Content: 'x', Type: 'text', DeviceId: 'd', Timestamp: `2026-01-01T10:${mm}:00.0000000Z`, Signature: signature };
}

function file(signature: string, minute: number, size: number): ClipboardEntry {
  const entry: ClipboardEntry = text(signature, minute);
  entry.Type = 'file';
  entry.Content = JSON.stringify({ FileName: 'f', FileHash: signature, FileSize: size });
  return entry;
}

function sig(entry: ClipboardEntry): string {
  return entry.Signature ?? '';
}

// Floors kept in memory, as the preferences would keep them.
class MemoryFloors {
  json: string = '{}';
  writes: number = 0;

  backend(): FloorsBackend {
    return {
      read: () => Promise.resolve(this.json),
      write: (json: string) => {
        this.json = json;
        this.writes++;
        return Promise.resolve();
      },
    };
  }
}

function traces(keys: string[], history: boolean, trust: boolean): InstallTraces {
  return { settingsKeys: keys, hasHistory: history, hasTrustStore: trust };
}

export default function peerCapsTest() {
  describe('PeerCaps', () => {
    it('namesTheCapsAsTheOtherPlatformsDo', 0, () => {
      expect(HISTORY_100_CAP).assertEqual('history-100');
      expect(BIG_FILES_CAP).assertEqual('big-files');
      expect(BIG_FILE_BYTES).assertEqual(Math.pow(2, 30));
      expect(LEGACY_HEAD_KEYS).assertEqual(25);
    });

    it('tellsALegacy25PeerFromItsHandshake', 0, () => {
      const old: PeerTraits = traitsOf('p', 2, ['file-ack']);
      expect(old.legacy25).assertTrue();
      expect(old.bigFiles).assertFalse();
      expect(old.id).assertEqual('p');
      const fresh: PeerTraits = traitsOf('p', 2, ['file-ack', 'history-100', 'big-files']);
      expect(fresh.legacy25).assertFalse();
      expect(fresh.bigFiles).assertTrue();
      // A v1 peer keeps the newest-25 path of its own, not the legacy-25 head.
      expect(traitsOf('p', 1, []).legacy25).assertFalse();
      expect(traitsOf('p', 1, []).bigFiles).assertFalse();
    });

    it('aFileIsBigOnlyOver1GiB', 0, () => {
      expect(isBigFile(BIG_FILE_BYTES)).assertFalse();
      expect(isBigFile(BIG_FILE_BYTES + 1)).assertTrue();
      expect(isBigFileEntry(file('f', 1, BIG_FILE_BYTES + 1))).assertTrue();
      expect(isBigFileEntry(file('f', 1, BIG_FILE_BYTES))).assertFalse();
      expect(isBigFileEntry(text('t', 1))).assertFalse();
      const broken: ClipboardEntry = file('f', 1, 1);
      broken.Content = 'not json';
      expect(isBigFileEntry(broken)).assertFalse();
      const stringSize: ClipboardEntry = file('f', 1, 1);
      stringSize.Content = `{"FileSize":"${BIG_FILE_BYTES + 1}"}`;
      expect(isBigFileEntry(stringSize)).assertFalse();
    });

    it('offersABigFileOnlyToAPeerThatTakesIt', 0, () => {
      const big: ClipboardEntry = file('f', 1, BIG_FILE_BYTES + 1);
      expect(offerable(big, NEW_PEER)).assertTrue();
      expect(offerable(big, traitsOf('p', 2, []))).assertFalse();
      expect(offerable(text('t', 1), traitsOf('p', 2, []))).assertTrue();
    });

    it('leavesOutWhatIsAtOrBeforeALegacy25PeersFloor', 0, () => {
      const history: ClipboardEntry[] = [text('a', 1), text('b', 2), text('c', 3), file('big', 4, BIG_FILE_BYTES + 1)];
      const floor: number = unixMillis(history[1].Timestamp);
      const old: PeerTraits = traitsOf('p', 2, []);
      expect(entriesFor(history, old, floor).map(sig).join(',')).assertEqual('c');
      expect(entriesFor(history, old, 0).map(sig).join(',')).assertEqual('a,b,c');
      // A new peer has no floor, whatever is passed.
      expect(entriesFor(history, NEW_PEER, floor).map(sig).join(',')).assertEqual('a,b,c,big');
    });

    it('findsTheNewestTimeAmongTheDeletedItemsHere', 0, () => {
      const history: ClipboardEntry[] = [text('a', 1), text('b', 5), text('c', 3)];
      expect(newestTimeOf(history, ['a', 'c', 'zz'], sig)).assertEqual(unixMillis(history[2].Timestamp));
      expect(newestTimeOf(history, ['zz'], sig)).assertEqual(0);
    });
  });

  describe('HistoryFloors', () => {
    it('raisesNeverLowersAndDrops', 0, async (done: Function) => {
      const store: MemoryFloors = new MemoryFloors();
      const floors: HistoryFloors = new HistoryFloors(store.backend());
      expect(await floors.get('p')).assertEqual(0);
      await floors.raise('p', 500);
      await floors.raise('p', 200);
      expect(await floors.get('p')).assertEqual(500);
      expect(store.writes).assertEqual(1);
      await floors.raise('q', 0);
      expect(await floors.get('q')).assertEqual(0);
      await floors.drop('p');
      expect(await floors.get('p')).assertEqual(0);
      expect(store.json).assertEqual('{}');
      done();
    });

    it('keepsTheFloorsAcrossRestarts', 0, async (done: Function) => {
      const store: MemoryFloors = new MemoryFloors();
      await new HistoryFloors(store.backend()).raise('p', 700);
      const again: HistoryFloors = new HistoryFloors(store.backend());
      expect(await again.get('p')).assertEqual(700);
      done();
    });

    it('readsOnlyPositiveNumbers', 0, () => {
      expect(parseFloors('nonsense').size).assertEqual(0);
      expect(parseFloors('[1,2]').size).assertEqual(0);
      const floors: Map<string, number> = parseFloors('{"a":5,"b":"6","c":-1,"d":null}');
      expect(floors.size).assertEqual(1);
      expect(floors.get('a')).assertEqual(5);
      expect(floorsJson(floors)).assertEqual('{"a":5}');
    });
  });

  describe('InstallAge', () => {
    it('aFreshInstallStartsWithNotificationsOff', 0, () => {
      expect(isExistingInstall(traces([], false, false))).assertFalse();
      expect(notifyReceivedAtFirstRun(traces([], false, false))).assertFalse();
    });

    it('anUpgradeKeepsNotificationsOn', 0, () => {
      expect(notifyReceivedAtFirstRun(traces(['last_seen_clip_count'], false, false))).assertTrue();
      expect(notifyReceivedAtFirstRun(traces([], true, false))).assertTrue();
      expect(notifyReceivedAtFirstRun(traces([], false, true))).assertTrue();
    });
  });
}
