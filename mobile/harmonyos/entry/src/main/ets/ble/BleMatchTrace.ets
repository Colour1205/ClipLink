// The candidates line BleController logs when the match changes: who is a
// candidate, whether the advert and scan run, and when there is nobody, why
// not, per trusted peer.

import { BleKeyRing, PeerKeyRecord } from '../identity/BleKeyRing';
import { BleBackoff } from '../networking/BleBackoff';
import { BleFallback } from '../networking/BleFallback';
import { BleTrace } from './BleTrace';

export interface MatchState {
  trusted: string[];
  candidates: string[];
  advert: boolean;
  scan: boolean;
}

export interface PeerChecks {
  ring: BleKeyRing;
  fallback: BleFallback;
  backoff: BleBackoff;
  hasLink: (deviceId: string) => boolean;
}

// Why a trusted peer is not a candidate. withMs: notQuiet carries the time
// left (-1: the fallback counts it as linked), left out of what counts as a change.
function reason(c: PeerChecks, deviceId: string, withMs: boolean): string {
  const p: PeerKeyRecord | undefined = c.ring.state.peers.find((r: PeerKeyRecord) => r.deviceId === deviceId);
  if (p === undefined || p.current.length === 0) return 'noPeerKey';
  if (p.ackedGen <= 0) return 'noAck';
  if (c.hasLink(deviceId)) return 'link';
  if (!c.fallback.isQuiet(deviceId)) return withMs ? `notQuiet(${c.fallback.quietLeftMs(deviceId)})` : 'notQuiet';
  if (c.backoff.isBackedOff(deviceId)) return 'backoff';
  return 'ok';
}

function reasons(trace: BleTrace, c: PeerChecks, trusted: string[], withMs: boolean): string {
  return trusted.map((id: string) => `${trace.id(id)} ${reason(c, id, withMs)}`).join(', ');
}

// The scan flag is shown but is not a change by itself: after 30 min the scan
// runs 10 s a minute, and a dial pauses it, which would rewrite the line.
export function traceMatch(trace: BleTrace, s: MatchState, c: PeerChecks): void {
  const ids: string = s.candidates.map((id: string) => trace.id(id)).join(',');
  const base: string = `ble: candidates=[${ids}] advert=${s.advert}`;
  const head: string = `${base} scan=${s.scan}`;
  if (s.candidates.length > 0) {
    trace.changed('match', head, base);
  } else if (s.trusted.length === 0) {
    trace.changed('match', `${head} (no trusted peers)`, `${base} (no trusted peers)`);
  } else {
    trace.changed('match', `${head} why: ${reasons(trace, c, s.trusted, true)}`,
      `${base} why: ${reasons(trace, c, s.trusted, false)}`);
  }
}
