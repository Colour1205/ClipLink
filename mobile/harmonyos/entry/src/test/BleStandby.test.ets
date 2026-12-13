import { describe, it, expect } from '@ohos/hypium';
import {
  DUAL_SEND_MAX_LINE, HEARTBEAT_MS, IP_SILENCE_MS, STANDBY_TICK_MS, TAG_LABEL, dualSendable, ipLooksDead, ipLostLine,
  ipLostPayload, parseIpLostTag, sealedLineBytes, sessionTag
} from '../main/ets/networking/StandbySignals';
import { SenderOrder } from '../main/ets/networking/SenderOrder';
import { StandbyLink, StandbyLinks } from '../main/ets/networking/StandbyLinks';
import { DRAIN_HARD_MS, DrainingLink, LinkDrain } from '../main/ets/networking/LinkDrain';
import { BLE_STANDBY_CAP, takesStandby } from '../main/ets/networking/PeerCaps';
import { isLanAddress, ranOverLostNetwork } from '../main/ets/networking/LostNetwork';
import { asciiBytes } from '../main/ets/ble/BleBytes';
import { StandbyVectors, VECTORS, fromHex, toHex } from './BleVectors';

const S: StandbyVectors = VECTORS.standby;

class Clock {
  t: number = 0;
  now = (): number => this.t;
}

class FakeLink implements StandbyLink {
  peerDeviceId: string;
  peerCaps: string[];
  isBleLink: boolean;
  sessionTag: string;
  silentMs: number = 0;
  isIdle: boolean = true;
  isClosed: boolean = false;
  sent: string[] = [];

  constructor(peer: string, ble: boolean, tag: string = '', caps: string[] = [BLE_STANDBY_CAP]) {
    this.peerDeviceId = peer;
    this.isBleLink = ble;
    this.sessionTag = tag;
    this.peerCaps = caps;
  }

  send(json: string): Promise<void> {
    this.sent.push(json);
    return Promise.resolve();
  }

  close(): void {
    this.isClosed = true;
  }
}

class Pair {
  map: Map<string, FakeLink> = new Map<string, FakeLink>();
  logs: string[] = [];
  clock: Clock = new Clock();
  standby: StandbyLinks<FakeLink>;

  constructor() {
    this.standby = new StandbyLinks<FakeLink>({
      mapLink: (id: string) => this.map.get(id),
      log: (message: string) => { this.logs.push(message); },
      label: (id: string) => id,
    }, this.clock.now);
  }

  // An IP link in the map and a parked BLE link beside it.
  up(ipTag: string): FakeLink[] {
    const ip: FakeLink = new FakeLink('pc', false, ipTag);
    const ble: FakeLink = new FakeLink('pc', true, 'bletag0000000000');
    this.map.set('pc', ip);
    this.standby.park(ble);
    return [ip, ble];
  }

  done(): void {
    this.standby.slot.closeAll();
  }
}

class DrainLink implements DrainingLink {
  keep: boolean;
  isIdle: boolean = true;
  isClosed: boolean = false;

  constructor(keep: boolean) {
    this.keep = keep;
  }

  close(): void {
    this.isClosed = true;
  }
}

function repeat(text: string, count: number): string {
  let out: string = '';
  for (let i = 0; i < count; i++) out += text;
  return out;
}

// Hot standby (docs/ble-wire.md §10, docs/ble-v2-plan.md §8).
export default function bleStandbyTest() {
  describe('BleStandby', () => {
    it('sessionTagMatchesTheVectors', 0, () => {
      expect(toHex(asciiBytes(TAG_LABEL))).assertEqual(S.tag_prefix);
      expect(sessionTag(fromHex(S.session_key))).assertEqual(S.tag);
      expect(sessionTag(fromHex(S.other_session_key))).assertEqual(S.other_tag);
      expect(S.cap).assertEqual(BLE_STANDBY_CAP);
    });

    it('ipLostLineMatchesTheVectors', 0, () => {
      expect(ipLostPayload(S.tag)).assertEqual(S.ip_lost_payload);
      expect(ipLostLine(S.tag)).assertEqual(S.ip_lost_line);
      expect(parseIpLostTag(S.ip_lost_payload)).assertEqual(S.tag);
      expect(parseIpLostTag(`{"Session":"${S.tag.toUpperCase()}"}`)).assertNull();
      expect(parseIpLostTag('{"Session":"0c69"}')).assertNull();
      expect(parseIpLostTag('{"Session":12}')).assertNull();
      expect(parseIpLostTag('null')).assertNull();
      expect(parseIpLostTag('not json')).assertNull();
    });

    // Values are compared, not bytes: System.Text.Json may escape characters.
    it('jsonEscapesInTheTagAreTheSameValue', 0, () => {
      const escaped: string = '{"\\u0053ession":"' + S.tag + '"}';
      expect(parseIpLostTag(escaped)).assertEqual(S.tag);
    });

    it('timersMatchTheVectors', 0, () => {
      expect(HEARTBEAT_MS).assertEqual(S.limits.heartbeat_ms);
      expect(IP_SILENCE_MS).assertEqual(S.limits.ip_silence_ms);
      expect(STANDBY_TICK_MS).assertEqual(S.limits.standby_tick_ms);
      expect(DUAL_SEND_MAX_LINE).assertEqual(S.limits.dual_send_max_line_bytes);
    });

    it('ipLooksDeadAt6500msOnlyWhileTheStandbyHearsThePeer', 0, () => {
      expect(ipLooksDead(6499, 0)).assertFalse();
      expect(ipLooksDead(6500, 0)).assertTrue();
      expect(ipLooksDead(6500, 6499)).assertTrue();
      expect(ipLooksDead(6500, 6500)).assertFalse();
      expect(ipLooksDead(20000, 20000)).assertFalse();
    });

    it('dualSendsEntriesUpTo4096SealedBytesAndEveryDelete', 0, () => {
      expect(sealedLineBytes(3044)).assertEqual(4096);
      expect(sealedLineBytes(3045)).assertEqual(4100);
      expect(dualSendable('entry', repeat('a', 3044))).assertTrue();
      expect(dualSendable('entry', repeat('a', 3045))).assertFalse();
      // Two UTF-8 bytes each.
      expect(dualSendable('entry', repeat('é', 1522))).assertTrue();
      expect(dualSendable('entry', repeat('é', 1523))).assertFalse();
      expect(dualSendable('delete', repeat('a', 100000))).assertTrue();
      expect(dualSendable('history_head', 'x')).assertFalse();
    });

    it('anOlderEntryFromTheSameSenderIsNotApplied', 0, () => {
      const order: SenderOrder = new SenderOrder();
      expect(order.admit('pc', 2000)).assertTrue();
      expect(order.admit('pc', 1999)).assertFalse();
      expect(order.admit('pc', 2000)).assertTrue();
      // Another sender's clock is its own.
      expect(order.admit('tablet', 5)).assertTrue();
      expect(order.admit('pc', 2001)).assertTrue();
    });

    it('takesStandbyReadsTheCap', 0, () => {
      expect(takesStandby(['ble', BLE_STANDBY_CAP])).assertTrue();
      expect(takesStandby(['ble'])).assertFalse();
    });

    it('aKeptLinkStaysWithNoTimerAndIsWatched', 0, () => {
      const clock: Clock = new Clock();
      const drain: LinkDrain<DrainLink> = new LinkDrain<DrainLink>(clock.now, (l: DrainLink) => l.keep);
      const watched: string[] = [];
      drain.watch((id: string) => { watched.push(id); });
      const kept: DrainLink = new DrainLink(true);
      const other: DrainLink = new DrainLink(false);
      drain.drain('a', kept);
      drain.drain('b', other);
      drain.ipProven('a');
      drain.ipProven('b');
      clock.t = DRAIN_HARD_MS;
      drain.check();
      expect(kept.isClosed).assertFalse();
      expect(other.isClosed).assertTrue();
      expect(drain.get('a') === kept).assertTrue();
      expect(drain.get('b')).assertNull();
      expect(watched.join(',')).assertEqual('a');
      drain.closeAll();
    });

    it('parksOnlyACapPeersLinkAsStandby', 0, () => {
      const p: Pair = new Pair();
      p.up('aaaaaaaaaaaaaaaa');
      expect(p.standby.standbyOf('pc') !== null).assertTrue();
      p.standby.slot.drain('old', new FakeLink('old', true, '', ['ble']));
      expect(p.standby.standbyOf('old')).assertNull();
      p.done();
    });

    it('dualSendGoesOnTheStandby', 0, () => {
      const p: Pair = new Pair();
      const ble: FakeLink = p.up('aaaaaaaaaaaaaaaa')[1];
      p.standby.dualSend('pc', 'entry', '{"Type":"entry"}');
      p.standby.dualSend('pc', 'entry', repeat('a', 3045));
      p.standby.dualSend('pc', 'delete', '{"Type":"delete"}');
      p.standby.dualSend('nobody', 'delete', '{"Type":"delete"}');
      expect(ble.sent.join('|')).assertEqual('{"Type":"entry"}|{"Type":"delete"}');
      p.done();
    });

    it('ipLostWithTheCurrentTagClosesIpAndAStaleTagDoesNot', 0, () => {
      const p: Pair = new Pair();
      const links: FakeLink[] = p.up(S.tag);
      p.standby.ipLost(links[1], ipLostPayload(S.other_tag));
      expect(links[0].isClosed).assertFalse();
      p.standby.ipLost(links[1], '{"Session":');
      expect(links[0].isClosed).assertFalse();
      p.standby.ipLost(links[1], S.ip_lost_payload);
      expect(links[0].isClosed).assertTrue();
      // Told by the peer: nothing goes back on promotion.
      p.standby.promoted(links[0], links[1]);
      expect(links[1].sent.length).assertEqual(0);
      p.done();
    });

    it('theSideThatClosedIpSendsIpLostOnce', 0, () => {
      const p: Pair = new Pair();
      const links: FakeLink[] = p.up(S.tag);
      links[0].close();
      p.standby.promoted(links[0], links[1]);
      expect(links[1].sent.join('|')).assertEqual(S.ip_lost_line);
      p.done();
    });

    // A socket error looks the same as the peer's close here: sent either way.
    it('ipLostAlsoWhenTheSocketClosedUnderIt', 0, () => {
      const p: Pair = new Pair();
      const links: FakeLink[] = p.up(S.tag);
      links[0].isClosed = true;
      p.standby.promoted(links[0], links[1]);
      expect(links[1].sent.join('|')).assertEqual(S.ip_lost_line);
      p.done();
    });

    it('aParkedLinkKeepsTheHeadAppliesDeletesAndIgnoresTheRest', 0, () => {
      const p: Pair = new Pair();
      const ble: FakeLink = p.up(S.tag)[1];
      expect(p.standby.parkedMessage(ble, 'delete', '{}')).assertTrue();
      expect(p.standby.parkedMessage(ble, 'history_head', 'head1')).assertFalse();
      expect(p.standby.parkedMessage(ble, 'history_request', '{}')).assertFalse();
      expect(p.logs.some((l: string) => l.startsWith('ignored history_request'))).assertTrue();
      expect(p.standby.takeHead(ble)).assertEqual('head1');
      expect(p.standby.takeHead(ble)).assertUndefined();
      p.standby.parkedMessage(ble, 'history_head', 'head2');
      p.standby.linkGone(ble);
      expect(p.standby.takeHead(ble)).assertUndefined();
      p.done();
    });

    it('lanAddressesArePrivateLinkLocalOrLoopback', 0, () => {
      expect(isLanAddress('192.168.1.20')).assertTrue();
      expect(isLanAddress('10.0.0.1')).assertTrue();
      expect(isLanAddress('172.16.0.1')).assertTrue();
      expect(isLanAddress('172.32.0.1')).assertFalse();
      expect(isLanAddress('169.254.3.4')).assertTrue();
      expect(isLanAddress('::ffff:192.168.0.5')).assertTrue();
      expect(isLanAddress('fe80::1')).assertTrue();
      expect(isLanAddress('fd12::1')).assertTrue();
      // Tailscale and the internet are off the LAN.
      expect(isLanAddress('100.101.102.103')).assertFalse();
      expect(isLanAddress('8.8.8.8')).assertFalse();
      expect(isLanAddress('2001:db8::1')).assertFalse();
    });

    it('aLostNetworkTakesItsOwnLinksOrOnlyLanOnesWhenUnknown', 0, () => {
      expect(ranOverLostNetwork('192.168.1.2', '192.168.1.9', ['192.168.1.2'])).assertTrue();
      expect(ranOverLostNetwork('10.0.0.2', '192.168.1.9', ['192.168.1.2'])).assertFalse();
      expect(ranOverLostNetwork(null, '192.168.1.9', ['192.168.1.2'])).assertTrue();
      expect(ranOverLostNetwork(null, '100.64.0.9', ['192.168.1.2'])).assertFalse();
      expect(ranOverLostNetwork('100.70.0.2', '100.64.0.9', null)).assertFalse();
      expect(ranOverLostNetwork('192.168.1.2', '192.168.1.9', null)).assertTrue();
      expect(ranOverLostNetwork(null, null, null)).assertTrue();
    });

    it('silentIpClosesWhileTheStandbyIsAlive', 0, () => {
      const p: Pair = new Pair();
      const links: FakeLink[] = p.up(S.tag);
      links[0].silentMs = IP_SILENCE_MS;
      links[1].silentMs = IP_SILENCE_MS;
      p.standby.slot.check();
      expect(links[0].isClosed).assertFalse();
      links[1].silentMs = 1000;
      p.standby.slot.check();
      expect(links[0].isClosed).assertTrue();
      p.done();
    });
  });
}
