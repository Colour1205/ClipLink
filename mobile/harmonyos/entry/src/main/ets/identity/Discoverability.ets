// Discoverability: who can find this device and ask to pair with it.
//
// On is how every build before this setting behaved: beacons go out every
// 2 s and anyone's pairing request gets through. Off hides the device from
// devices that don't trust it: no broadcast beacon, a beacon reply only to
// trusted devices, and a stranger's request dropped without a word. When
// pairing is Off except while the pairing screen is open and the app is in
// front. Hidden never means deaf: beacons are still heard and trusted devices
// still dialled, and pairing the user starts from here (Nearby, QR, address,
// link) always works, because the user asked for it.
//
// The same rule is in every platform's engine (ClipLinkEngine.cs,
// ClipLinkEngine.kt, SyncEngine.swift): change them together.

export type Discoverability = 'on' | 'pairing' | 'off';

// Every build before the setting was On, so a missing value is On.
export const DEFAULT_DISCOVERABILITY: Discoverability = 'on';

// The stored text back as a mode; anything unknown is the default, so a
// value written by a later build never hides a device by accident.
export function parseDiscoverability(raw: string): Discoverability {
  if (raw === 'off' || raw === 'pairing' || raw === 'on') return raw;
  return DEFAULT_DISCOVERABILITY;
}

// Whether a device that doesn't trust this one may find it and ask to pair,
// right now. Every gate reads this fresh, so a change needs no restart.
export function visibleToStrangers(mode: Discoverability, pairingScreenOpen: boolean, inForeground: boolean): boolean {
  if (mode === 'on') return true;
  if (mode === 'pairing') return pairingScreenOpen && inForeground;
  return false;
}
