// Debug builds only: the advert shape rotates every PROBE_SLOT_MS, so a scan
// on another device shows which shape (if any) this phone really sends.
// 0: the normal advert (token in the scan response); 1: the same advert with
// no scan response; 2: mode 1 through the older, synchronous advertising API.
// Debug builds also don't scan while probing: a PC never advertises anyway.

import BuildProfile from 'BuildProfile';

export const ADVERT_PROBE: boolean = BuildProfile.DEBUG;
export const PROBE_SLOT_MS: number = 20000;
export const PROBE_MODES: number = 3;
export const PROBE_NAMES: string[] = ['normal', 'no-response', 'old-api'];

export function probeMode(now: number = Date.now()): number {
  return ADVERT_PROBE ? Math.floor(now / PROBE_SLOT_MS) % PROBE_MODES : 0;
}
