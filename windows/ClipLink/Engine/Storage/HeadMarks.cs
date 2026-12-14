namespace ClipboardDaemon.Storage;

// Which tombstones each peer has surely heard, for the head a promoted standby
// sends (docs/ble-wire.md, section 10.4). Every head sent on a link in use
// leaves its peer's mark: DeletedEntries.Mark as it was read for that head,
// the link, and when. The link's close is noted. A head whose link stayed
// open HeadSettleMs after it was sent counts as received (a link the peer
// stops hearing is closed by the watchdogs well before), so a delta from its
// mark lists every tombstone recorded since, and with that head the newest
// HistoryHead.MaxDeleted are covered as a full head would. Otherwise there is
// no base and the full head goes. Kept in memory only: a restart sends full
// heads. Links are plain objects, to keep this free of the networking types.
public sealed class HeadMarks
{
    // Longer than any watchdog takes to close a link that went silent: Windows
    // closes after 15 s without a byte, but it notes bytes and checks only on
    // its 3 s tick, so up to 21 s after the last one (HarmonyOS: 9 s on a 3 s
    // tick, up to 12 s). A head lost as the network died would otherwise look
    // settled. 3 s more for a slow link's latency.
    public const long HeadSettleMs = 24000;

    private sealed record Mark(object Link, long Seq, long SentAtMs, long? ClosedAtMs);

    private readonly Dictionary<string, Mark> marks = new();
    private readonly object gate = new();
    private readonly long settleMs;

    public HeadMarks(long settleMs = HeadSettleMs) => this.settleMs = settleMs;

    // A head with tombstones up to seq went to peer on link at nowMs.
    public void Sent(string peer, object link, long seq, long nowMs)
    {
        lock (gate) marks[peer] = new Mark(link, seq, nowMs, null);
    }

    // link closed at nowMs: a mark it carries stops growing older.
    public void Closed(object link, long nowMs)
    {
        lock (gate)
        {
            foreach (var (peer, mark) in marks.Where(pair => pair.Value.Link == link && pair.Value.ClosedAtMs == null).ToList())
            {
                marks[peer] = mark with { ClosedAtMs = nowMs };
            }
        }
    }

    // The mark a delta head to peer may start from, or null for a full head.
    public long? DeltaBase(string peer, long nowMs)
    {
        lock (gate)
        {
            if (!marks.TryGetValue(peer, out var mark)) return null;
            return (mark.ClosedAtMs ?? nowMs) - mark.SentAtMs >= settleMs ? mark.Seq : null;
        }
    }

    // The peer was removed: its next head is full.
    public void Forget(string peer)
    {
        lock (gate) marks.Remove(peer);
    }
}
