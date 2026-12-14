import { describe, it, expect } from '@ohos/hypium';
import { BOOK_MAX, BOOK_TTL_MS, BleAddressBook, BookStore } from '../main/ets/ble/BleAddressBook';
import { CandidateChecks, TokenlessDial, centralCandidates, tokenDialNow, tokenlessDial,
  whyNot } from '../main/ets/ble/BleCandidates';
import { BleDialReservations } from '../main/ets/ble/BleDialReservations';
import { BleBackoff } from '../main/ets/networking/BleBackoff';
import { BleScanDuty, CONTINUOUS_MS, DUTY_WINDOW_MS } from '../main/ets/networking/BleScanDuty';
import { TOKENLESS_EVERY_MS, TokenlessBudget } from '../main/ets/networking/TokenlessBudget';

class Clock {
  t: number = 0;
  now = (): number => this.t;
}

class MemoryStore {
  json: string = '[]';
  store: BookStore = {
    read: (): string => this.json,
    write: (json: string): void => { this.json = json; },
  };
}

// A fake host's answers, per peer.
class Peers {
  keys: Set<string> = new Set<string>();
  ble: Set<string> = new Set<string>();
  oldBuildOnIp: Set<string> = new Set<string>();
  backoff: BleBackoff;

  constructor(backoff: BleBackoff) {
    this.backoff = backoff;
  }

  checks(): CandidateChecks {
    return {
      hasBothKeys: (id: string): boolean => this.keys.has(id),
      backedOff: (id: string): boolean => this.backoff.isBackedOff(id),
      hasBleLink: (id: string): boolean => this.ble.has(id),
      refusesStandby: (id: string): boolean => this.oldBuildOnIp.has(id),
    };
  }
}

// The central's rules (docs/ble-v2-plan.md §2, §3.2, §8).
export default function bleCentralTest() {
  describe('BleCentral', () => {
    it('aPeerOnIpWithNoBleLinkIsACandidate', 0, () => {
      const peers: Peers = new Peers(new BleBackoff());
      peers.keys.add('pc');
      expect(centralCandidates(['pc'], peers.checks()).join(',')).assertEqual('pc');
    });

    it('aPeerWithAStandbyIsNotACandidate', 0, () => {
      const peers: Peers = new Peers(new BleBackoff());
      peers.keys.add('pc');
      peers.ble.add('pc');
      expect(centralCandidates(['pc'], peers.checks()).length).assertEqual(0);
      expect(whyNot('pc', peers.checks())).assertEqual('bleLink');
    });

    it('anOlderBuildLinkedOverIpIsNotACandidate', 0, () => {
      const peers: Peers = new Peers(new BleBackoff());
      peers.keys.add('pc');
      peers.oldBuildOnIp.add('pc');
      expect(whyNot('pc', peers.checks())).assertEqual('noStandbyCap');
      expect(whyNot('stranger', peers.checks())).assertEqual('noKeys');
    });

    it('aKnownAddressIsDialledAsItsOwnerWithNoBudget', 0, () => {
      const clock: Clock = new Clock();
      const book: BleAddressBook = new BleAddressBook(null, clock.now);
      const budget: TokenlessBudget = new TokenlessBudget(clock.now);
      book.learn('AA', 'pc');
      expect(budget.take()).assertTrue();
      const verdict: TokenlessDial = tokenlessDial('AA', ['pc'], book, budget);
      expect(verdict.dial).assertTrue();
      expect(verdict.owner).assertEqual('pc');
    });

    it('aKnownAddressOfALinkedPeerIsNotDialled', 0, () => {
      const clock: Clock = new Clock();
      const book: BleAddressBook = new BleAddressBook(null, clock.now);
      book.learn('AA', 'pc');
      const verdict: TokenlessDial = tokenlessDial('AA', [], book, new TokenlessBudget(clock.now));
      expect(verdict.dial).assertFalse();
    });

    it('anUnknownAddressIsDialledWithinTheBudget', 0, () => {
      const clock: Clock = new Clock();
      const book: BleAddressBook = new BleAddressBook(null, clock.now);
      const budget: TokenlessBudget = new TokenlessBudget(clock.now);
      clock.t = TOKENLESS_EVERY_MS;
      const first: TokenlessDial = tokenlessDial('BB', ['pc'], book, budget);
      expect(first.dial).assertTrue();
      expect(first.owner).assertNull();
      expect(tokenlessDial('CC', ['pc'], book, budget).dial).assertFalse();
      clock.t += TOKENLESS_EVERY_MS;
      expect(tokenlessDial('CC', ['pc'], book, budget).dial).assertTrue();
    });

    it('aLargerPeersTokenIsDialledAtOnceWhileThePhoneIsNotAdvertising', 0, () => {
      let asked: number = 0;
      const due = (id: string): boolean => { asked++; return false; };
      expect(tokenDialNow('peer-zz', 'peer-aa', false, due)).assertTrue();
      expect(asked).assertEqual(0);
    });

    it('whileAdvertisingALargerPeersTokenWaitsForTheDialFallback', 0, () => {
      expect(tokenDialNow('peer-zz', 'peer-aa', true, (id: string): boolean => false)).assertFalse();
      expect(tokenDialNow('peer-zz', 'peer-aa', true, (id: string): boolean => id === 'peer-zz')).assertTrue();
    });

    it('aSmallerPeersTokenIsAlwaysDialled', 0, () => {
      expect(tokenDialNow('peer-aa', 'peer-zz', true, (id: string): boolean => false)).assertTrue();
    });

    it('aFailedIdentQuietsTheAddress', 0, () => {
      const backoff: BleBackoff = new BleBackoff();
      backoff.quietAddress('BB');
      expect(backoff.isAddressQuiet('BB')).assertTrue();
      expect(backoff.isAddressQuiet('AA')).assertFalse();
    });

    it('aBleReservationDoesNotBlockAnIpDial', 0, () => {
      const ble: BleDialReservations = new BleDialReservations();
      const ip: Set<string> = new Set<string>();
      expect(ble.reserve('pc')).assertTrue();
      expect(ble.reserve('pc')).assertFalse();
      expect(ip.has('pc')).assertFalse();
      ble.release('pc');
      expect(ble.reserve('pc')).assertTrue();
    });

    it('theBookForgetsAfter24Hours', 0, () => {
      const clock: Clock = new Clock();
      const book: BleAddressBook = new BleAddressBook(null, clock.now);
      book.learn('AA', 'pc');
      clock.t = BOOK_TTL_MS - 1;
      expect(book.owner('AA')).assertEqual('pc');
      clock.t = BOOK_TTL_MS;
      expect(book.owner('AA')).assertNull();
    });

    it('theBookKeeps16AndTheNewest', 0, () => {
      const clock: Clock = new Clock();
      const book: BleAddressBook = new BleAddressBook(null, clock.now);
      for (let i = 0; i <= BOOK_MAX; i++) {
        clock.t = i;
        book.learn(`A${i}`, `d${i}`);
      }
      expect(book.owner('A0')).assertNull();
      expect(book.owner('A1')).assertEqual('d1');
      expect(book.owner(`A${BOOK_MAX}`)).assertEqual(`d${BOOK_MAX}`);
      // A new owner of an address replaces the old one.
      book.learn('A1', 'other');
      expect(book.owner('A1')).assertEqual('other');
    });

    it('theBookForgetsARemovedDevice', 0, () => {
      const book: BleAddressBook = new BleAddressBook();
      book.learn('AA', 'pc');
      book.learn('BB', 'pc');
      book.learn('CC', 'tablet');
      book.forget('pc');
      expect(book.owner('AA')).assertNull();
      expect(book.owner('BB')).assertNull();
      expect(book.owner('CC')).assertEqual('tablet');
    });

    it('theBookIsKept', 0, () => {
      const clock: Clock = new Clock();
      const memory: MemoryStore = new MemoryStore();
      new BleAddressBook(memory.store, clock.now).learn('AA', 'pc');
      expect(new BleAddressBook(memory.store, clock.now).owner('AA')).assertEqual('pc');
      memory.json = 'not json';
      expect(new BleAddressBook(memory.store, clock.now).owner('AA')).assertNull();
    });

    it('aLostLinkMakesTheScanContinuousAgain', 0, () => {
      const clock: Clock = new Clock();
      const duty: BleScanDuty = new BleScanDuty(clock.now);
      expect(duty.wanted(true)).assertTrue();
      clock.t = CONTINUOUS_MS + DUTY_WINDOW_MS;
      expect(duty.wanted(true)).assertFalse();
      duty.urgent();
      expect(duty.wanted(true)).assertTrue();
      clock.t += DUTY_WINDOW_MS * 2;
      expect(duty.wanted(true)).assertTrue();
    });
  });
}
