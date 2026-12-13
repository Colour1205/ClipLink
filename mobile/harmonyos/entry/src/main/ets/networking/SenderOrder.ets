// The receiver's order rule for live entries (docs/ble-wire.md §10.5): with a
// standby, a short entry can arrive twice and a big one only over IP, so the
// newer of two may land first. A live entry from a peer goes on the clipboard
// only if its time is at least the newest this run applied from that same peer;
// an older one goes into the history only. One sender's clock is compared only
// with itself, so clock skew between devices plays no part. Windows has the
// same in Engine/Networking/SenderOrder.cs.

import { EntryBatch } from '../crypto/EntryBatch';
import { takesStandby } from './PeerCaps';

// Whether the rule covers an entry: only one that came on a link whose
// handshake named ble-standby on both sides, and only one with no Batch (a
// batch's items keep their group rules). Windows: conn.Standby && entry.Batch
// == null. Any other entry is applied as before.
export function orderRuleCovers(ownCaps: string[], peerCaps: string[], batch: EntryBatch | null | undefined): boolean {
  return takesStandby(ownCaps) && takesStandby(peerCaps) && (batch === undefined || batch === null);
}

export class SenderOrder {
  private newest: Map<string, number> = new Map<string, number>();

  // Whether an entry from `sender` at `millis` (Unix ms) may go on the
  // clipboard. A yes counts it as applied.
  admit(sender: string, millis: number): boolean {
    const newest: number | undefined = this.newest.get(sender);
    if (newest !== undefined && millis < newest) return false;
    this.newest.set(sender, millis);
    return true;
  }
}
