import { describe, it, expect } from '@ohos/hypium';
import { BleFallback, CANDIDATE_QUIET_MS } from '../main/ets/networking/BleFallback';
import { BleBackoff, FIRST_BACKOFF_MS, LATER_BACKOFF_MS, ADDRESS_QUIET_MS } from '../main/ets/networking/BleBackoff';
import { TOKENLESS_EVERY_MS, TOKEN_FIRST_MS, TokenlessBudget } from '../main/ets/networking/TokenlessBudget';
import { BleKeyExchange } from '../main/ets/networking/BleKeyExchange';
import { BleKeyStore } from '../main/ets/identity/BleKeyStore';
import { BleScanDuty, CONTINUOUS_MS, DUTY_PERIOD_MS, DUTY_WINDOW_MS } from '../main/ets/networking/BleScanDuty';
import { DRAIN_HARD_MS, DRAIN_SETTLE_MS, DrainingLink, LinkDrain } from '../main/ets/networking/LinkDrain';
import {
  bleKeyAckPayload, bleKeyPayload, parseBleKey, parseBleKeyAck, ReceivedBleKey
} from '../main/ets/networking/BleKeyEnvelopes';
import { BleKeyRing, PREVIOUS_KEPT_MS, SWITCH_AFTER_MS, emptyKeyState } from '../main/ets/identity/BleKeyRing';
import { PeerBleKey } from '../main/ets/ble/BleBytes';
import { BleKeyVectors, VECTORS, fromHex, toHex } from './BleVectors';

const K: BleKeyVectors = VECTORS.ble_key;

class Clock {
  t: number = 0;
  now = (): number => this.t;
}

class FakeLink implements DrainingLink {
  isIdle: boolean = true;
  isClosed: boolean = false;
  close(): void {
    this.isClosed = true;
  }
}

// Counts up from 1, so every "random" key is different and known.
class Counter {
  n: number = 0;
  bytes = (count: number): Uint8Array => {
    this.n++;
    return new Uint8Array(count).fill(this.n);
  };
}

function ownByte(ring: BleKeyRing): number {
  const own: Uint8Array | null = ring.ownInUse();
  return own === null ? -1 : own[0];
}

function keyIds(keys: PeerBleKey[]): string {
  return keys.map((k: PeerBleKey) => `${k.deviceId}:${k.key[0]}`).join(',');
}

// When BLE takes over and gives back (docs/ble-fallback-design.md §1), and
// the key rules (docs/ble-wire.md §3).
export default function bleFallbackTest() {
  describe('BleFallback', () => {
    it('aPeerIsQuietAfter20sWithoutALink', 0, () => {
      const clock: Clock = new Clock();
      const fallback: BleFallback = new BleFallback(clock.now);
      expect(fallback.isQuiet('a')).assertFalse();
      fallback.start();
      clock.t = CANDIDATE_QUIET_MS - 1;
      expect(fallback.isQuiet('a')).assertFalse();
      clock.t = CANDIDATE_QUIET_MS;
      expect(fallback.isQuiet('a')).assertTrue();
      fallback.linkUp('a');
      expect(fallback.isQuiet('a')).assertFalse();
      clock.t = 30000;
      fallback.linkDown('a', false);
      clock.t = 30000 + CANDIDATE_QUIET_MS - 1;
      expect(fallback.isQuiet('a')).assertFalse();
      clock.t = 30000 + CANDIDATE_QUIET_MS;
      expect(fallback.isQuiet('a')).assertTrue();
    });

    it('ipDyingSoonAfterBleClosedGoesBackAtOnce', 0, () => {
      const clock: Clock = new Clock();
      const fallback: BleFallback = new BleFallback(clock.now);
      fallback.start();
      fallback.linkUp('a');
      clock.t = 1000;
      fallback.linkDown('a', true);
      fallback.linkUp('a');
      clock.t = 50000;
      fallback.linkDown('a', false);
      expect(fallback.isQuiet('a')).assertTrue();
      fallback.linkUp('a');
      clock.t = 200000;
      fallback.linkDown('a', false);
      expect(fallback.isQuiet('a')).assertFalse();
      // A draining BLE link that closed while IP carried on counts too.
      fallback.linkUp('a');
      fallback.bleClosed('a');
      clock.t = 250000;
      fallback.linkDown('a', false);
      expect(fallback.isQuiet('a')).assertTrue();
    });

    it('backsOffAfterThreeCountedFailures', 0, () => {
      const clock: Clock = new Clock();
      const backoff: BleBackoff = new BleBackoff(clock.now);
      backoff.countFailure('a');
      backoff.countFailure('a');
      expect(backoff.isBackedOff('a')).assertFalse();
      backoff.countFailure('a');
      expect(backoff.isBackedOff('a')).assertTrue();
      clock.t = FIRST_BACKOFF_MS;
      expect(backoff.isBackedOff('a')).assertFalse();
      backoff.countFailure('a');
      clock.t = FIRST_BACKOFF_MS + LATER_BACKOFF_MS - 1;
      expect(backoff.isBackedOff('a')).assertTrue();
      backoff.succeeded('a');
      expect(backoff.isBackedOff('a')).assertFalse();
    });

    it('aConnectErrorIsRetriedOnceBeforeItCounts', 0, () => {
      const clock: Clock = new Clock();
      const backoff: BleBackoff = new BleBackoff(clock.now);
      expect(backoff.connectFailed('a')).assertTrue();
      expect(backoff.connectFailed('a')).assertFalse();
      expect(backoff.connectFailed('a')).assertTrue();
      backoff.connectWorked('a');
      expect(backoff.connectFailed('a')).assertTrue();
      backoff.countFailure('a');
      expect(backoff.isBackedOff('a')).assertFalse();
      expect(backoff.connectFailed('a')).assertFalse();
      expect(backoff.isBackedOff('a')).assertTrue();
    });

    it('anAddressIsLeftAloneFor2Minutes', 0, () => {
      const clock: Clock = new Clock();
      const backoff: BleBackoff = new BleBackoff(clock.now);
      backoff.quietAddress('AA');
      clock.t = ADDRESS_QUIET_MS - 1;
      expect(backoff.isAddressQuiet('AA')).assertTrue();
      clock.t = ADDRESS_QUIET_MS;
      expect(backoff.isAddressQuiet('AA')).assertFalse();
    });

    it('scansContinuouslyThenTenSecondsAMinute', 0, () => {
      const clock: Clock = new Clock();
      const duty: BleScanDuty = new BleScanDuty(clock.now);
      expect(duty.wanted(false)).assertFalse();
      expect(duty.wanted(true)).assertTrue();
      clock.t = CONTINUOUS_MS - 1;
      expect(duty.wanted(true)).assertTrue();
      clock.t = CONTINUOUS_MS + DUTY_WINDOW_MS - 1;
      expect(duty.wanted(true)).assertTrue();
      clock.t = CONTINUOUS_MS + DUTY_WINDOW_MS;
      expect(duty.wanted(true)).assertFalse();
      clock.t = CONTINUOUS_MS + DUTY_PERIOD_MS;
      expect(duty.wanted(true)).assertTrue();
      clock.t = CONTINUOUS_MS + DUTY_PERIOD_MS + DUTY_WINDOW_MS;
      duty.hit();
      expect(duty.wanted(true)).assertTrue();
    });

    it('aDrainingLinkClosesOnceIdleAfter30sOrHardAt60s', 0, () => {
      const clock: Clock = new Clock();
      const drain: LinkDrain<FakeLink> = new LinkDrain<FakeLink>(clock.now);
      const idle: FakeLink = new FakeLink();
      const busy: FakeLink = new FakeLink();
      busy.isIdle = false;
      drain.drain('a', idle);
      drain.drain('b', busy);
      clock.t = DRAIN_HARD_MS;
      drain.check();
      expect(idle.isClosed || busy.isClosed).assertFalse();
      drain.ipProven('a');
      drain.ipProven('b');
      clock.t += DRAIN_SETTLE_MS;
      drain.check();
      expect(idle.isClosed).assertTrue();
      expect(busy.isClosed).assertFalse();
      clock.t += DRAIN_HARD_MS - DRAIN_SETTLE_MS;
      drain.check();
      expect(busy.isClosed).assertTrue();
      expect(drain.has('a') || drain.has('b')).assertFalse();
    });

    it('aDrainingLinkComesBackWhenIpDies', 0, () => {
      const clock: Clock = new Clock();
      const drain: LinkDrain<FakeLink> = new LinkDrain<FakeLink>(clock.now);
      const link: FakeLink = new FakeLink();
      drain.drain('a', link);
      expect(drain.takeBack('a') === link).assertTrue();
      expect(drain.takeBack('a')).assertNull();
      const closed: FakeLink = new FakeLink();
      drain.drain('a', closed);
      closed.close();
      expect(drain.takeBack('a')).assertNull();
    });

    it('keyEnvelopesMatchTheVectors', 0, () => {
      expect(bleKeyPayload(fromHex(K.key), 1)).assertEqual(K.envelope_payload);
      expect(bleKeyAckPayload(1)).assertEqual(K.ack_payload);
      const received: ReceivedBleKey | null = parseBleKey(K.envelope_payload);
      expect(received?.gen).assertEqual(1);
      expect(toHex(received?.key ?? new Uint8Array(0))).assertEqual(K.key);
      expect(parseBleKeyAck(K.ack_payload)).assertEqual(1);
    });

    it('badKeyEnvelopesAreDropped', 0, () => {
      expect(parseBleKey('{"Key":"AAEC","Gen":1}')).assertNull();
      expect(parseBleKey('{"Key":"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=","Gen":0}')).assertNull();
      expect(parseBleKey('{"Key":"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=","Gen":1.5}')).assertNull();
      expect(parseBleKey('{"Key":"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=","Gen":4294967296}')).assertNull();
      expect(parseBleKey('null')).assertNull();
      expect(parseBleKeyAck('{"Gen":"1"}')).assertNull();
    });

    it('theNewKeyIsUsedOnceEveryBlePeerAckedItOrAfter7Days', 0, () => {
      const clock: Clock = new Clock();
      const random: Counter = new Counter();
      const ring: BleKeyRing = new BleKeyRing(emptyKeyState(), clock.now);
      ring.ensureOwn(random.bytes);
      expect(ownByte(ring)).assertEqual(1);
      ring.noteCap('a', true);
      ring.noteCap('b', false);
      ring.acked('a', 1);
      ring.rotate(random.bytes);
      expect(ring.newest?.gen).assertEqual(2);
      expect(ownByte(ring)).assertEqual(1);
      expect(ring.needsSend('a')).assertTrue();
      ring.acked('a', 2);
      expect(ownByte(ring)).assertEqual(2);
      expect(ring.needsSend('a')).assertFalse();
      ring.rotate(random.bytes);
      expect(ownByte(ring)).assertEqual(2);
      clock.t = SWITCH_AFTER_MS;
      expect(ownByte(ring)).assertEqual(3);
      expect(ring.state.self.length).assertEqual(2);
    });

    it('aPeersOldKeyIsTriedFor8Days', 0, () => {
      const clock: Clock = new Clock();
      const ring: BleKeyRing = new BleKeyRing(emptyKeyState(), clock.now);
      expect(ring.hasBothKeys('a')).assertFalse();
      expect(ring.accept('a', new Uint8Array(32).fill(7), 1)).assertTrue();
      expect(ring.accept('a', new Uint8Array(32).fill(7), 1)).assertFalse();
      expect(ring.hasBothKeys('a')).assertFalse();
      ring.acked('a', 1);
      expect(ring.hasBothKeys('a')).assertTrue();
      // A reinstalled peer starts again at Gen 1, with a new key.
      expect(ring.accept('a', new Uint8Array(32).fill(9), 1)).assertTrue();
      expect(keyIds(ring.peerKeys())).assertEqual('a:9,a:7');
      clock.t = PREVIOUS_KEPT_MS;
      expect(keyIds(ring.peerKeys())).assertEqual('a:9');
      expect(ring.forget('a')).assertTrue();
      expect(keyIds(ring.peerKeys())).assertEqual('');
    });

    it('tokenlessDialsKeepToTheBudget', 0, () => {
      let now: number = 0;
      const budget: TokenlessBudget = new TokenlessBudget(() => now);
      expect(budget.take()).assertTrue();
      now = TOKENLESS_EVERY_MS - 1;
      expect(budget.take()).assertFalse();
      now = TOKENLESS_EVERY_MS;
      budget.tokenSeen();
      now = TOKENLESS_EVERY_MS + TOKEN_FIRST_MS - 1;
      expect(budget.take()).assertFalse();
      now = TOKENLESS_EVERY_MS + TOKEN_FIRST_MS;
      expect(budget.take()).assertTrue();
    });

    it('noKeyIsAckedBeforeTheKeysAreRead', 0, async () => {
      const sent: string[] = [];
      const exchange: BleKeyExchange = new BleKeyExchange(new BleKeyStore());
      await exchange.handle('ble_key', `{"Key":"${'A'.repeat(43)}=","Gen":1}`, 'peer',
        (json: string) => { sent.push(json); return Promise.resolve(); });
      expect(sent.length).assertEqual(0);
    });
  });
}
