// Whether devices that don't trust this one can find it right now, and what
// changes when that flips (see identity/Discoverability.ets). The page keeps
// the inputs as its own state, for the UI; this reads them fresh through the
// functions below, so there is one copy of each and nothing to drift.

import { Discoverability, visibleToStrangers } from '../identity/Discoverability';
import { TrustedDevice } from '../identity/TrustStore';
import { BeaconGates } from './BeaconGates';
import { trustedBeaconTargets } from './BeaconTargets';
import { PeerBeacon } from './Discovery';
import { sameIdentityKey } from './PeerConnection';

// What visibility is worked out from.
export interface VisibilityInputs {
  mode: () => Discoverability;
  pairingScreenOpen: () => boolean;
  inForeground: () => boolean;
}

// Who this device trusts and has heard, for the gates of a hidden device.
export interface VisibilityTrust {
  trusted: () => TrustedDevice[];
  heard: () => PeerBeacon[];
  isBlocked: (deviceId: string) => boolean;
}

// What the page does when visibility or the mode changes.
export interface VisibilityEffects {
  // A beacon at once, so a device that just became visible is found now
  // rather than at the next tick.
  announce: () => void;
  // Closes a stranger's waiting request, with its dialog and notification.
  withdrawStrangerRequest: () => void;
  applyMode: (mode: Discoverability) => void;
  storeMode: (mode: Discoverability) => Promise<void>;
}

export class StrangerVisibility {
  private readonly inputs: VisibilityInputs;
  private readonly trust: VisibilityTrust;
  private readonly effects: VisibilityEffects;

  constructor(inputs: VisibilityInputs, trust: VisibilityTrust, effects: VisibilityEffects) {
    this.inputs = inputs;
    this.trust = trust;
    this.effects = effects;
  }

  isVisible(): boolean {
    return visibleToStrangers(this.inputs.mode(), this.inputs.pairingScreenOpen(), this.inputs.inForeground());
  }

  // What discovery asks before each beacon. Hidden, a trusted device still
  // hears this one, by a reply or at its own address, so two hidden devices
  // that trust each other keep finding each other.
  beaconGates(): BeaconGates {
    return {
      isAnnouncing: (): boolean => this.isVisible(),
      shouldAnswer: (deviceId: string): boolean => this.isVisible()
        || (this.isTrusted(deviceId) && !this.trust.isBlocked(deviceId)),
      hiddenTargets: (): string[] => trustedBeaconTargets(this.trust.trusted(), this.trust.heard(),
        (deviceId: string) => this.trust.isBlocked(deviceId)),
    };
  }

  // Wraps anything that can show or hide this device: the mode, the pairing
  // screen, the app coming and going. Shown, it says so at once. Hidden, a
  // stranger's waiting request goes without a word - "unpair" would wipe the
  // trust the user's own new device has already given.
  change(apply: () => void): void {
    const wasVisible: boolean = this.isVisible();
    apply();
    const visible: boolean = this.isVisible();
    if (visible === wasVisible) return;
    if (visible) {
      this.effects.announce();
    } else {
      this.effects.withdrawStrangerRequest();
    }
  }

  // The user picked a mode. It takes effect before it is stored, and stays
  // for this run even if storing fails.
  async pickMode(mode: Discoverability): Promise<void> {
    if (mode === this.inputs.mode()) return;
    this.change(() => { this.effects.applyMode(mode); });
    try {
      await this.effects.storeMode(mode);
    } catch (e) {
      // not saved - this run still follows it
    }
  }

  private isTrusted(deviceId: string): boolean {
    return this.trust.trusted().some((d: TrustedDevice) => sameIdentityKey(d.publicKey, deviceId));
  }
}
