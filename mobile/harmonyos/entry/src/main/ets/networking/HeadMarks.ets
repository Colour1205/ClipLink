// Which tombstones each peer has surely heard, for the head a promoted standby
// sends (docs/ble-wire.md §10.4). Every head sent on a link in use leaves its
// peer's mark: the tombstone count (DeletedEntries.forHead) as it was read for
// that head, the link, and when. The link's close is noted. A head whose link
// stayed open HEAD_SETTLE_MS after it was sent counts as received (a link the
// peer stops hearing is closed by the watchdogs well before), so a delta from
// its mark lists every tombstone recorded since, and with that head the newest
// MAX_HEAD_DELETED are covered as a full head would. Otherwise there is no base
// and the full head goes. In memory only: a restart sends full heads. Same
// rules as Windows' HeadMarks.cs.

// Longer than any watchdog takes to close a link that went silent: Windows
// closes after 15 s without a byte, but it notes bytes and checks only on its
// 3 s tick, so up to 21 s after the last one (HarmonyOS: 9 s on a 3 s tick, up
// to 12 s). A head lost as the network died would otherwise look settled. 3 s
// more for a slow link's latency. Same as Windows' HeadMarks.HeadSettleMs.
export const HEAD_SETTLE_MS: number = 24000;

interface Mark {
  link: string;
  seq: number;
  sentAt: number;
  closedAt: number | null;
}

export class HeadMarks {
  private marks: Map<string, Mark> = new Map<string, Mark>();
  private settleMs: number;

  constructor(settleMs: number = HEAD_SETTLE_MS) {
    this.settleMs = settleMs;
  }

  // A head with tombstones up to seq went to peer on link at now.
  sent(peer: string, link: string, seq: number, now: number): void {
    this.marks.set(peer, { link: link, seq: seq, sentAt: now, closedAt: null });
  }

  // link closed at now: a mark it carries stops growing older.
  closed(link: string, now: number): void {
    this.marks.forEach((mark: Mark) => {
      if (mark.link === link && mark.closedAt === null) mark.closedAt = now;
    });
  }

  // The mark a delta head to peer may start from, or null for a full head.
  deltaBase(peer: string, now: number): number | null {
    const mark: Mark | undefined = this.marks.get(peer);
    if (mark === undefined) return null;
    return (mark.closedAt ?? now) - mark.sentAt >= this.settleMs ? mark.seq : null;
  }

  // The peer was removed: its next head is full.
  forget(peer: string): void {
    this.marks.delete(peer);
  }
}
