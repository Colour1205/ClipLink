// Who the central dials, the plain rules (docs/ble-v2-plan.md §2, §3.2): a
// trusted peer with both keys, not backed off, with no BLE link in either
// slot, is a candidate whether or not IP is up; only an older build that is
// linked over IP and can't keep a standby is left out. A tokenless advert
// from an address Ident already proved is dialled as its owner when that owner
// is a candidate and ignored when not; an unknown one goes within the
// tokenless budget.

import { BleAddressBook } from './BleAddressBook';
import { TokenlessBudget } from '../networking/TokenlessBudget';

export interface CandidateChecks {
  hasBothKeys: (deviceId: string) => boolean;
  backedOff: (deviceId: string) => boolean;
  hasBleLink: (deviceId: string) => boolean;
  refusesStandby: (deviceId: string) => boolean;
}

// Why a trusted peer is not a candidate, or 'ok'.
export function whyNot(deviceId: string, c: CandidateChecks): string {
  if (!c.hasBothKeys(deviceId)) return 'noKeys';
  if (c.hasBleLink(deviceId)) return 'bleLink';
  if (c.refusesStandby(deviceId)) return 'noStandbyCap';
  if (c.backedOff(deviceId)) return 'backoff';
  return 'ok';
}

export function centralCandidates(trusted: string[], c: CandidateChecks): string[] {
  return trusted.filter((id: string) => whyNot(id, c) === 'ok');
}

export interface TokenlessDial {
  // Dial at all.
  dial: boolean;
  // Who the book says it is, or null for an unknown address.
  owner: string | null;
}

// A tokenless sighting at `address`. The budget is spent only on a dial to an
// unknown address.
export function tokenlessDial(address: string, candidates: string[], book: BleAddressBook,
  budget: TokenlessBudget): TokenlessDial {
  const owner: string | null = book.owner(address);
  if (owner !== null) return { dial: candidates.includes(owner), owner: owner };
  return { dial: budget.take(), owner: null };
}

// A token match to `owner`. While this phone advertises, both sides can dial,
// so the larger key dials, as on IP, and the other waits for the dial
// fallback. While it doesn't (a PC's advert seen from a busy phone), nobody
// else will dial: dial at once.
export function tokenDialNow(owner: string, ownId: string, advertising: boolean,
  fallbackDue: (deviceId: string) => boolean): boolean {
  if (!advertising || owner < ownId) return true;
  return fallbackDue(owner);
}
