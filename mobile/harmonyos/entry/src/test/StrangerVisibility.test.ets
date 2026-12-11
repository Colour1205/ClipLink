import { describe, it, expect } from '@ohos/hypium';
import { Discoverability } from '../main/ets/identity/Discoverability';
import { TrustedDevice } from '../main/ets/identity/TrustStore';
import { BeaconGates } from '../main/ets/networking/BeaconGates';
import { PeerBeacon } from '../main/ets/networking/Discovery';
import { StrangerVisibility } from '../main/ets/networking/StrangerVisibility';

// The page's side of StrangerVisibility, as plain fields, with a count of
// every effect it asked for.
class FakePage {
  mode: Discoverability = 'on';
  pairingOpen: boolean = false;
  inForeground: boolean = true;
  trusted: TrustedDevice[] = [];
  heard: PeerBeacon[] = [];
  blocked: string[] = [];
  announced: number = 0;
  withdrawn: number = 0;
  stored: Discoverability[] = [];
  storeFails: boolean = false;
}

function visibilityFor(page: FakePage): StrangerVisibility {
  return new StrangerVisibility(
    {
      mode: (): Discoverability => page.mode,
      pairingScreenOpen: (): boolean => page.pairingOpen,
      inForeground: (): boolean => page.inForeground,
    },
    {
      trusted: (): TrustedDevice[] => page.trusted,
      heard: (): PeerBeacon[] => page.heard,
      isBlocked: (deviceId: string): boolean => page.blocked.indexOf(deviceId) >= 0,
    },
    {
      announce: (): void => { page.announced++; },
      withdrawStrangerRequest: (): void => { page.withdrawn++; },
      applyMode: (mode: Discoverability): void => { page.mode = mode; },
      storeMode: (mode: Discoverability): Promise<void> => {
        if (page.storeFails) return Promise.reject(new Error('no prefs'));
        page.stored.push(mode);
        return Promise.resolve();
      },
    });
}

function trusted(publicKey: string, address?: string): TrustedDevice {
  const d: TrustedDevice = { publicKey: publicKey, address: address };
  return d;
}

// Whether visibility is read fresh, what a flip does, and the gates a hidden
// device gives discovery.
export default function strangerVisibilityTest() {
  describe('StrangerVisibility', () => {
    it('followsThePageStateWithoutBeingTold', 0, () => {
      const page: FakePage = new FakePage();
      const v: StrangerVisibility = visibilityFor(page);
      expect(v.isVisible()).assertTrue();
      page.mode = 'off';
      expect(v.isVisible()).assertFalse();
    });

    it('announcesWhenItBecomesVisible', 0, () => {
      const page: FakePage = new FakePage();
      page.mode = 'pairing';
      const v: StrangerVisibility = visibilityFor(page);
      v.change(() => { page.pairingOpen = true; });
      expect(page.announced).assertEqual(1);
      expect(page.withdrawn).assertEqual(0);
    });

    it('withdrawsAStrangersRequestWhenItTurnsHidden', 0, () => {
      const page: FakePage = new FakePage();
      page.mode = 'pairing';
      page.pairingOpen = true;
      const v: StrangerVisibility = visibilityFor(page);
      v.change(() => { page.inForeground = false; });
      expect(page.withdrawn).assertEqual(1);
      expect(page.announced).assertEqual(0);
    });

    it('doesNothingWhenVisibilityStaysTheSame', 0, () => {
      const page: FakePage = new FakePage();
      const v: StrangerVisibility = visibilityFor(page);
      v.change(() => { page.pairingOpen = true; });
      v.change(() => { page.inForeground = false; });
      expect(page.announced).assertEqual(0);
      expect(page.withdrawn).assertEqual(0);
    });

    it('appliesAndStoresAPickedMode', 0, async () => {
      const page: FakePage = new FakePage();
      const v: StrangerVisibility = visibilityFor(page);
      await v.pickMode('off');
      expect(page.mode).assertEqual('off');
      expect(page.stored.length).assertEqual(1);
      expect(page.withdrawn).assertEqual(1);
      await v.pickMode('off');
      expect(page.stored.length).assertEqual(1);
    });

    it('keepsAPickedModeThatCouldNotBeStored', 0, async () => {
      const page: FakePage = new FakePage();
      page.storeFails = true;
      const v: StrangerVisibility = visibilityFor(page);
      await v.pickMode('pairing');
      expect(page.mode).assertEqual('pairing');
    });

    it('answersEveryoneWhileVisible', 0, () => {
      const page: FakePage = new FakePage();
      const gates: BeaconGates = visibilityFor(page).beaconGates();
      expect(gates.isAnnouncing()).assertTrue();
      expect(gates.shouldAnswer('stranger')).assertTrue();
    });

    it('answersOnlyTrustedUnblockedDevicesWhileHidden', 0, () => {
      const page: FakePage = new FakePage();
      page.mode = 'off';
      page.trusted = [trusted('A', '10.0.0.2'), trusted('B', '10.0.0.3')];
      page.blocked = ['B'];
      const gates: BeaconGates = visibilityFor(page).beaconGates();
      expect(gates.isAnnouncing()).assertFalse();
      expect(gates.shouldAnswer('A')).assertTrue();
      expect(gates.shouldAnswer('B')).assertFalse();
      expect(gates.shouldAnswer('stranger')).assertFalse();
      const targets: string[] = gates.hiddenTargets();
      expect(targets.length).assertEqual(1);
      expect(targets[0]).assertEqual('10.0.0.2');
    });
  });
}
