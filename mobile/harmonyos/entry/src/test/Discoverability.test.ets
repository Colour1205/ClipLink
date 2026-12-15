import { describe, it, expect } from '@ohos/hypium';
import { parseDiscoverability, visibleToStrangers } from '../main/ets/identity/Discoverability';
import { trustedBeaconTargets } from '../main/ets/networking/BeaconTargets';
import { PeerBeacon } from '../main/ets/networking/Discovery';
import { TrustedDevice } from '../main/ets/identity/TrustStore';

function beacon(deviceId: string, senderIp: string): PeerBeacon {
  const b: PeerBeacon = { tcpPort: 49001, deviceId: deviceId, proof: null, address: null, name: null, senderIp: senderIp };
  return b;
}

function trusted(publicKey: string, address?: string): TrustedDevice {
  const d: TrustedDevice = { publicKey: publicKey, address: address };
  return d;
}

// Discoverability: the stored mode, who may find this device, and where a
// hidden one still sends its beacon.
export default function discoverabilityTest() {
  describe('Discoverability', () => {
    it('readsAMissingOrUnknownValueAsOn', 0, () => {
      expect(parseDiscoverability('')).assertEqual('on');
      expect(parseDiscoverability('sometimes')).assertEqual('on');
      expect(parseDiscoverability('off')).assertEqual('off');
      expect(parseDiscoverability('pairing')).assertEqual('pairing');
    });

    it('isVisibleWhenOnWhateverTheScreen', 0, () => {
      expect(visibleToStrangers('on', false, false)).assertTrue();
    });

    it('isNeverVisibleWhenOff', 0, () => {
      expect(visibleToStrangers('off', true, true)).assertFalse();
    });

    it('needsThePairingScreenOpenAndInFrontWhenPairing', 0, () => {
      expect(visibleToStrangers('pairing', true, true)).assertTrue();
      expect(visibleToStrangers('pairing', true, false)).assertFalse();
      expect(visibleToStrangers('pairing', false, true)).assertFalse();
    });

    it('beaconsHiddenToEveryKnownAddressOfTrustedDevicesOnce', 0, () => {
      const targets: string[] = trustedBeaconTargets(
        [trusted('A', '10.0.0.2'), trusted('B'), trusted('C', '10.0.0.4')],
        [beacon('A', '10.0.0.2'), beacon('B', '10.0.0.3'), beacon('S', '10.0.0.9')],
        (id: string) => id === 'C');
      expect(targets.length).assertEqual(2);
      expect(targets.indexOf('10.0.0.2') >= 0).assertTrue();
      expect(targets.indexOf('10.0.0.3') >= 0).assertTrue();
    });
  });
}
