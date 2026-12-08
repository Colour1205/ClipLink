// Auto connect: the passcode's auto-trust with an on/off switch. On with a
// passcode stored is the passcode behaviour (a proof in beacons and the
// handshake, and auto-trust of a device that proves the same passcode). Off
// behaves as if no passcode were set, but the passcode stays stored, so
// turning it back on needs no retyping. The always-on reconnect to devices
// already trusted is a different thing and never follows this switch.

// What the switch starts as on the first run of the build that added it:
// on for someone who had set a passcode (they were using auto-trust), off
// for everyone else.
export function autoConnectAtFirstRun(hasPasscode: boolean): boolean {
  return hasPasscode;
}

// Whether the passcode is in use right now.
export function autoConnectActive(enabled: boolean, hasPasscode: boolean): boolean {
  return enabled && hasPasscode;
}

// What a flip of the switch does: turning it on without a passcode first
// asks for one (it only goes on once one is set; cancelling leaves it off).
export type AutoConnectStep = 'enable' | 'ask-passcode' | 'disable';

export function autoConnectStep(turnOn: boolean, hasPasscode: boolean): AutoConnectStep {
  if (!turnOn) return 'disable';
  return hasPasscode ? 'enable' : 'ask-passcode';
}
