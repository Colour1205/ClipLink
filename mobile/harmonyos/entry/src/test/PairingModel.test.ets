import { describe, it, expect } from '@ohos/hypium';
import { PeerBeacon } from '../main/ets/networking/Discovery';
import {
  NearbyPeer, NearbyPeersMemo, PAIRING_QR_WIDE_MIN_VP, fingerprintBlocks, fingerprintSpaced, nearbyPeers, pairingQrCompact
} from '../main/ets/pairing/PairingModel';

function beacon(deviceId: string, name: string | null): PeerBeacon {
  return { tcpPort: 49000, deviceId, proof: null, address: null, name, senderIp: '192.168.1.2' };
}

function fp(deviceId: string): string {
  return `${deviceId.toUpperCase()}·0000`;
}

interface Trusted {
  publicKey: string;
}

interface Blocked {
  deviceId: string;
}

function same(a: string, b: string): boolean {
  return a === b;
}

function ids(peers: NearbyPeer[]): string {
  return peers.map((p: NearbyPeer) => p.deviceId).join(',');
}

// The Pair a device screen's nearby list, fingerprint blocks and QR card size.
export default function pairingModelTest() {
  describe('PairingModel', () => {
    it('splitsTheFingerprintIntoItsBlocks', 0, () => {
      const blocks: string[] = fingerprintBlocks('D820·5AD4');
      expect(blocks.length).assertEqual(2);
      expect(blocks[0]).assertEqual('D820');
      expect(blocks[1]).assertEqual('5AD4');
      expect(fingerprintSpaced('D820·5AD4')).assertEqual('D820 · 5AD4');
      expect(fingerprintBlocks('').length).assertEqual(0);
    });

    it('showsTheFullQrCardFromTheWideWidth', 0, () => {
      expect(pairingQrCompact(PAIRING_QR_WIDE_MIN_VP - 1)).assertTrue();
      expect(pairingQrCompact(PAIRING_QR_WIDE_MIN_VP)).assertFalse();
      // A phone (360-412 vp) gets the compact card at its narrowest only.
      expect(pairingQrCompact(360)).assertTrue();
      expect(pairingQrCompact(412)).assertFalse();
    });

    it('listsOnlyStrangersOncePerDeviceNeverItself', 0, () => {
      const beacons: PeerBeacon[] = [beacon('own', 'Me'), beacon('a', 'Desk'), beacon('a', 'Desk'), beacon('t', 'Paired')];
      const peers: NearbyPeer[] = nearbyPeers(beacons, (id: string) => id === 't', 'own', fp);
      expect(ids(peers)).assertEqual('a');
      expect(peers[0].fingerprint).assertEqual('A·0000');
    });

    it('ordersNamedFirstByNameThenByFingerprintNotByArrival', 0, () => {
      const beacons: PeerBeacon[] = [beacon('z', null), beacon('b', 'Zed'), beacon('y', null), beacon('c', 'Alpha')];
      expect(ids(nearbyPeers(beacons, () => false, 'own', fp))).assertEqual('c,b,y,z');
      const reordered: PeerBeacon[] = [beacons[3], beacons[1], beacons[0], beacons[2]];
      expect(ids(nearbyPeers(reordered, () => false, 'own', fp))).assertEqual('c,b,y,z');
    });

    it('keepsTheSameArrayUntilASourceIsReplaced', 0, () => {
      const memo: NearbyPeersMemo<Trusted, Blocked> = new NearbyPeersMemo<Trusted, Blocked>(
        (t: Trusted) => t.publicKey, (b: Blocked) => b.deviceId, same, fp);
      const beacons: PeerBeacon[] = [beacon('a', 'A'), beacon('b', 'B'), beacon('c', 'C')];
      const trusted: Trusted[] = [{ publicKey: 'a' }];
      const blocked: Blocked[] = [{ deviceId: 'b' }];
      const first: NearbyPeer[] = memo.get(beacons, trusted, blocked, 'own');
      expect(ids(first)).assertEqual('c');
      expect(memo.get(beacons, trusted, blocked, 'own') === first).assertTrue();
      const untrusted: NearbyPeer[] = memo.get(beacons, [], blocked, 'own');
      expect(untrusted === first).assertFalse();
      expect(ids(untrusted)).assertEqual('a,c');
    });
  });
}
