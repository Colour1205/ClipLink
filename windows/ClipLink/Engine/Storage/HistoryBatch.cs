namespace ClipboardDaemon.Storage;

// What a peer's history_batch does to this PC's history, as plain list work
// (no files, no locks, no network) so it can be tested on its own. The engine
// and HistoryAccess call it; see the docs' "Sharing history".
public static class HistoryBatch
{
    // One batch that adds at least this many new entries is shown as one
    // stack on the Synced page; fewer is just normal cards. (Every platform
    // uses the same number.)
    public const int GroupMinItems = 2;

    // The most entries a history_batch to a version 1 peer holds: that peer
    // keeps 25 anyway, and its line caps were sized for 25.
    public const int Version1MaxItems = 25;

    // What a version 1 peer is sent on connect: the newest Version1MaxItems
    // of history, in the order history lists them.
    public static List<ClipboardEntry> ForVersion1(IReadOnlyList<ClipboardEntry> history)
    {
        if (history.Count <= Version1MaxItems) return history.ToList();
        var newest = history.OrderByDescending(entry => entry.Timestamp).Take(Version1MaxItems)
            .ToHashSet<ClipboardEntry>(ReferenceEqualityComparer.Instance);
        return history.Where(newest.Contains).ToList();
    }

    // What merging a batch into a history did. Added: the entries that are new
    // and are still in history afterwards, in the order the batch listed them.
    // Evicted: everything the cap pushed out (old entries, or new ones that
    // were older than all the rest). Duplicates: already in history (or twice
    // in the batch). Deleted: the user deleted them here earlier.
    public sealed record MergeResult(
        IReadOnlyList<ClipboardEntry> Added,
        IReadOnlyList<ClipboardEntry> Evicted,
        int Duplicates,
        int Deleted)
    {
        // Set by BatchGroups.ApplyBatch. HeadApplied: this connection's
        // history_head already added the newest entry (and what a received
        // item does besides), so the batch must not do it again. GroupChanged:
        // the group that head made is final now, which changes what the UI
        // shows even if the batch added nothing.
        public bool HeadApplied { get; init; }
        public bool GroupChanged { get; init; }
        // Set by BatchGroups.ApplyAnswer and ApplyBatch: the convenience item
        // that goes on the clipboard (null: none - nothing new was newer than
        // everything here, or one was put there moments ago and this one is
        // not newer, see BatchGroups.ApplyAnswer).
        public ClipboardEntry? Applied { get; init; }
    }

    // Adds every new, not deleted entry of incoming to history, then trims
    // once. Changes history in place. Nothing is notified or saved here: that
    // is one step for the whole batch, done by the caller.
    //
    // keep: an entry the trim must not drop (the convenience item, see
    // BatchGroups): the oldest of the others goes instead. keepNewestAdded: the
    // newest entry this call adds is kept in that way (it is what the caller
    // puts on the clipboard, even when it is older than the whole history).
    // keepIf, when given, is asked about that newest entry first, before the
    // trim: false and it is not kept (the caller does not put it on the
    // clipboard after all).
    public static MergeResult Merge(List<ClipboardEntry> history, IEnumerable<ClipboardEntry> incoming,
        Func<ClipboardEntry, bool> isDeleted, int maxItems, string? keep = null, bool keepNewestAdded = false,
        Func<ClipboardEntry, bool>? keepIf = null)
    {
        var added = new List<ClipboardEntry>();
        int duplicates = 0, deleted = 0;
        foreach (var entry in incoming)
        {
            if (history.Contains(entry))
            {
                duplicates++;
            }
            else if (isDeleted(entry))
            {
                deleted++;
            }
            else
            {
                history.Add(entry);
                added.Add(entry);
            }
        }
        if (keepNewestAdded && Newest(added) is { } newest && (keepIf == null || keepIf(newest))) keep = newest.Key();
        var evicted = TrimOldest(history, maxItems, keep);
        if (evicted.Count > 0)
        {
            // A new entry older than the whole history is added and trimmed
            // in the same step: it never was in history, so it is not "added".
            added.RemoveAll(evicted.Contains);
        }
        return new MergeResult(added, evicted, duplicates, deleted);
    }

    // The newest of these entries. (The first of equal timestamps wins, so the
    // result doesn't depend on how the OrderBy happens to break a tie.)
    public static ClipboardEntry? Newest(IEnumerable<ClipboardEntry> entries) =>
        entries.OrderByDescending(entry => entry.Timestamp).FirstOrDefault();

    // Whether adding entry to a history with nothing protected would trim it
    // straight away: the history is full and every entry in it is newer. (Of
    // equal times the one listed first goes, and entry would be listed last.)
    public static bool TrimmedAtOnce(IReadOnlyList<ClipboardEntry> history, ClipboardEntry entry, int maxItems) =>
        history.Count >= maxItems && history.All(e => entry.Timestamp < e.Timestamp);

    // The latest time in history, or null when it is empty: what an entry must
    // be newer than to count as fresh (see BatchGroups) - newer than
    // everything this PC already has.
    public static DateTime? LatestTime(IReadOnlyList<ClipboardEntry> history) =>
        history.Count == 0 ? null : history.Max(e => e.Timestamp);

    // Oldest-first eviction (by timestamp) down to maxItems. Returns what went.
    // The entry with the key keep is never the one that goes: the oldest of the
    // others does.
    public static List<ClipboardEntry> TrimOldest(List<ClipboardEntry> history, int maxItems, string? keep = null)
    {
        var evicted = new List<ClipboardEntry>();
        while (history.Count > maxItems)
        {
            var oldest = history.Where(e => keep == null || e.Key() != keep).OrderBy(e => e.Timestamp).FirstOrDefault();
            if (oldest == null) break; // only the kept one is left
            history.Remove(oldest);
            evicted.Add(oldest);
        }
        return evicted;
    }

    // What Apply did, in numbers and in entries. Rejected: a bad signature or
    // a maker this PC does not trust.
    public sealed record Outcome(IReadOnlyList<ClipboardEntry> Added, int Rejected, int Duplicates, int Deleted)
    {
        // As in MergeResult: the connection's history_head already took the newest entry.
        public bool HeadApplied { get; init; }
        // As in MergeResult: the convenience item to put on the clipboard.
        public ClipboardEntry? Applied { get; init; }
    }

    // A whole history_batch as one unit: each entry is checked (isAcceptable:
    // signature and trusted maker, isDeleted: the user deleted it here), all
    // the survivors are added in one step (add), and changed is called ONCE
    // if anything was added - never once per entry.
    public static Outcome Apply(IEnumerable<ClipboardEntry> entries, Func<ClipboardEntry, bool> isAcceptable,
        Func<ClipboardEntry, bool> isDeleted, Func<IReadOnlyList<ClipboardEntry>, MergeResult> add, Action changed)
    {
        var candidates = new List<ClipboardEntry>();
        int rejected = 0, deletedEarly = 0;
        foreach (var entry in entries)
        {
            if (entry == null || !isAcceptable(entry))
            {
                rejected++; // skip just this one, keep the rest of the batch
            }
            else if (isDeleted(entry))
            {
                deletedEarly++; // peers keep resending what was deleted here
            }
            else
            {
                candidates.Add(entry);
            }
        }
        var merged = add(candidates);
        if (merged.Added.Count > 0 || merged.GroupChanged)
        {
            changed();
        }
        return new Outcome(merged.Added, rejected, merged.Duplicates, merged.Deleted + deletedEarly) { HeadApplied = merged.HeadApplied, Applied = merged.Applied };
    }
}
