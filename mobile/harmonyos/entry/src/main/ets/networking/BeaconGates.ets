// What Discovery asks before each beacon it sends (see
// identity/Discoverability.ets). Every function is called fresh each time, so
// a change of mode, of the pairing screen or of the trusted list takes effect
// at the next beacon, with no restart.
export interface BeaconGates {
  // Broadcast to everyone on the LAN. False while hidden.
  isAnnouncing: () => boolean;
  // Whether a device whose beacon was heard gets this one's back by unicast.
  // While hidden, only trusted, unblocked devices do.
  shouldAnswer: (deviceId: string) => boolean;
  // Where to unicast a beacon instead while hidden: the addresses trusted
  // devices were last seen at. Without it, two hidden devices would never
  // hear each other once one of them got a new address.
  hiddenTargets: () => string[];
}

// No gates: a beacon for everyone, as before Discoverability existed.
export const OPEN_GATES: BeaconGates = {
  isAnnouncing: (): boolean => true,
  shouldAnswer: (): boolean => true,
  hiddenTargets: (): string[] => [],
};
