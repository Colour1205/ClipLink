// The candidates line BleController logs when the match changes: who is a
// candidate, whether the advert and scan run, and when there is nobody, why
// not, per trusted peer.

import { BleKeyRing, PeerKeyRecord } from '../identity/BleKeyRing';
import { CandidateChecks, whyNot } from './BleCandidates';
import { BleTrace } from './BleTrace';

export interface MatchState {
  trusted: string[];
  candidates: string[];
  advert: boolean;
  scan: boolean;
}

// Why a trusted peer is not a candidate, with the key detail.
function reason(ring: BleKeyRing, c: CandidateChecks, deviceId: string): string {
  const p: PeerKeyRecord | undefined = ring.state.peers.find((r: PeerKeyRecord) => r.deviceId === deviceId);
  if (p === undefined || p.current.length === 0) return 'noPeerKey';
  if (p.ackedGen <= 0) return 'noAck';
  return whyNot(deviceId, c);
}

function reasons(trace: BleTrace, ring: BleKeyRing, c: CandidateChecks, trusted: string[]): string {
  return trusted.map((id: string) => `${trace.id(id)} ${reason(ring, c, id)}`).join(', ');
}

// The scan flag is shown but is not a change by itself: after 30 min the scan
// runs 10 s a minute, and a dial pauses it, which would rewrite the line.
export function traceMatch(trace: BleTrace, s: MatchState, ring: BleKeyRing, c: CandidateChecks): void {
  const ids: string = s.candidates.map((id: string) => trace.id(id)).join(',');
  const base: string = `ble: candidates=[${ids}] advert=${s.advert}`;
  const head: string = `${base} scan=${s.scan}`;
  if (s.candidates.length > 0) {
    trace.changed('match', head, base);
  } else if (s.trusted.length === 0) {
    trace.changed('match', `${head} (no trusted peers)`, `${base} (no trusted peers)`);
  } else {
    const why: string = reasons(trace, ring, c, s.trusted);
    trace.changed('match', `${head} why: ${why}`, `${base} why: ${why}`);
  }
}
