namespace ClipboardDaemon.Storage;

// Received live entries that came as one batch (see BatchTag), gathered so
// the whole set goes on the clipboard in one write. Written one by one,
// every write replaced the last and only one item was left - for files, the
// first whose bytes finished.
//
// A batch is keyed by its maker and Id. It marks the clipboard (ClipboardMark)
// when its first member arrives: if anything newer goes on the clipboard
// before the batch is written - a copy made here, or another item ClipLink
// applies, another batch included - the batch is only stored, as a single
// slow file would be (see PendingApply). It is ready once all Count
// members are here and every one's bytes are, or once no new member came for
// QuietMs and the ones here have their bytes; bytes wait at most MaxWaitMs
// after the first member, then whatever has them goes on. Members the user
// deleted meanwhile are left out. Only the decisions are made here; the
// engine writes the clipboard. Thread-safe.
public sealed class ReceivedBatches
{
    public enum Outcome { Apply, StoreOnly }

    // A finished batch: Members (Index order) to put on the clipboard, or
    // only to keep in history. Since: the clipboard when it began - it goes
    // on only if nothing newer did since (ClipboardSync.addGroupToQueue).
    public sealed record Decision(Outcome Outcome, string Id, IReadOnlyList<ClipboardEntry> Members, ClipboardMark Since);

    private sealed class Open(ClipboardMark since, long armedAt, int count)
    {
        public ClipboardMark Since { get; } = since;
        public long ArmedAt { get; } = armedAt;
        public int Count { get; } = count;
        public long LastMemberAt { get; set; } = armedAt;
        public SortedDictionary<int, ClipboardEntry> Members { get; } = new();
    }

    // Finished batches remembered, so a member arriving late is only stored
    // and never overwrites the clipboard on its own.
    private const int MaxFinished = 64;

    private readonly object gate = new();
    private readonly Dictionary<(string DeviceId, string Id), Open> open = new();
    private readonly Queue<(string, string)> finishedOrder = new();
    private readonly HashSet<(string, string)> finished = new();
    private readonly long quietMs;
    private readonly long maxWaitMs;

    public ReceivedBatches(long quietMs, long maxWaitMs = PendingApply.MaxWaitMs)
    {
        this.quietMs = quietMs;
        this.maxWaitMs = maxWaitMs;
    }

    public bool IsEmpty
    {
        get { lock (gate) { return open.Count == 0; } }
    }

    // A member arrived (now: Environment.TickCount64 ms; clipboard: where the
    // clipboard stands). False if its batch is already finished: store it only.
    public bool Add(ClipboardEntry entry, long now, ClipboardMark clipboard)
    {
        var tag = entry.Batch ?? throw new ArgumentException("not a batch member", nameof(entry));
        var key = (entry.DeviceId, tag.Id);
        lock (gate)
        {
            if (finished.Contains(key)) return false;
            if (!open.TryGetValue(key, out var batch))
            {
                batch = new Open(clipboard, now, tag.Count);
                open[key] = batch;
            }
            // A different Count for the same Id is a broken sender: the first
            // one counts, and an Index beyond it is left to the store.
            if (tag.Index >= batch.Count) return false;
            batch.Members.TryAdd(tag.Index, entry);
            batch.LastMemberAt = now;
            return true;
        }
    }

    // The batches that are done now, each taken out once. changed: whether
    // anything newer went on the clipboard since a mark; isKept: whether a member is still in history and not
    // deleted; hasBytes: whether a member's content is all here (a file's
    // bytes in the FileStore).
    public List<Decision> Decide(long now, Func<ClipboardMark, bool> changed, Func<ClipboardEntry, bool> isKept, Func<ClipboardEntry, bool> hasBytes)
    {
        var done = new List<Decision>();
        lock (gate)
        {
            foreach (var (key, batch) in open.ToList())
            {
                var decision = DecideOne(key.Id, batch, now, changed, isKept, hasBytes);
                if (decision == null) continue;
                open.Remove(key);
                RememberFinished(key);
                done.Add(decision);
            }
        }
        return done;
    }

    private Decision? DecideOne(string id, Open batch, long now, Func<ClipboardMark, bool> changed, Func<ClipboardEntry, bool> isKept, Func<ClipboardEntry, bool> hasBytes)
    {
        var kept = batch.Members.Values.Where(isKept).ToList();
        if (kept.Count == 0 || changed(batch.Since)) return new Decision(Outcome.StoreOnly, id, kept, batch.Since);
        var ready = kept.Where(hasBytes).ToList();
        bool closed = batch.Members.Count == batch.Count || now - batch.LastMemberAt >= quietMs;
        bool expired = now - batch.ArmedAt > maxWaitMs;
        if (!(closed && ready.Count == kept.Count) && !expired) return null;
        return new Decision(ready.Count == 0 ? Outcome.StoreOnly : Outcome.Apply, id, ready.Count == 0 ? kept : ready, batch.Since);
    }

    private void RememberFinished((string, string) key)
    {
        if (!finished.Add(key)) return;
        finishedOrder.Enqueue(key);
        if (finishedOrder.Count > MaxFinished) finished.Remove(finishedOrder.Dequeue());
    }
}
