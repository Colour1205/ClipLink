using System.Text.Json;
using ClipboardDaemon.Networking;

namespace ClipboardDaemon.Storage;

// What one connected peer may be sent of this PC's history, from what its
// handshake named (see HandshakeMessage.Caps). Pure, so it can be tested on
// its own.
//
// Legacy25: a version 2 peer that didn't name "history-100" keeps 25 items.
// Its head lists at most the newest 25 keys, and none at or before its floor:
// the newest time among the entries removed here because that peer deleted
// them (see HistoryFloors). Without the floor, a Clear all there removed its
// 25 here, and the next head offered it the 25 before them, which it fetched.
//
// BigFiles: a peer that didn't name "big-files" refuses a file over 1 GiB (the
// builds before it never sent one), so such a file is never offered to it: not
// as a live entry, not in a head or a batch, and its bytes are never streamed.
//
// Link: what the link to it carries (see LinkPolicy); none means TCP, which
// carries everything.
public sealed record PeerSync(bool Legacy25, bool BigFiles, long? Floor = null, LinkPolicy? Link = null)
{
    // The biggest file a peer without "big-files" takes (exactly 1 GiB is fine).
    public const long LegacyMaxFileBytes = 1L << 30;

    // How many keys a head to a legacy-25 peer lists.
    public const int LegacyMaxKeys = 25;

    public static bool IsBigFile(long size) => size > LegacyMaxFileBytes;

    // Whether entry is a file over 1 GiB (by its signed FileSize).
    public static bool IsBig(ClipboardEntry entry)
    {
        if (entry.Type != "file") return false;
        try
        {
            return JsonSerializer.Deserialize<FilePayload>(entry.Content ?? "") is { } payload && IsBigFile(payload.FileSize);
        }
        catch (JsonException)
        {
            return false;
        }
    }

    // Whether this peer may be offered entry at all.
    public bool Takes(ClipboardEntry entry) => (BigFiles || !IsBig(entry)) && (Link?.Takes(entry) ?? true);

    // The version 2 head for this peer, listing at most maxKeys keys (fewer
    // for a legacy-25 peer, or on BLE) and at most HeadDeleted tombstones.
    public HistoryHead.SyncHead Head(IEnumerable<ClipboardEntry> history, IEnumerable<string> deletedNewestFirst, int maxKeys = HistoryHead.MaxKeys)
    {
        var link = Link ?? LinkPolicy.Tcp;
        var listed = link.ForHead(history.Where(entry => Takes(entry) && AboveFloor(entry)));
        int keys = Math.Min(Math.Min(maxKeys, link.HeadKeys), Legacy25 ? LegacyMaxKeys : HistoryHead.MaxKeys);
        return HistoryHead.ForSync(listed, deletedNewestFirst.Take(HeadDeleted), keys);
    }

    // How many tombstones a head to this peer lists, by its link.
    public int HeadDeleted => (Link ?? LinkPolicy.Tcp).HeadDeleted;

    private bool AboveFloor(ClipboardEntry entry) =>
        !Legacy25 || Floor is not { } floor || HistoryHead.UnixMs(entry.Timestamp) > floor;

    // The floor once these entries were removed because a legacy-25 peer
    // deleted them: the newest of their times, never lower than existing.
    // Null when nothing was removed and there was none.
    public static long? RaiseFloor(long? existing, IEnumerable<ClipboardEntry> removed)
    {
        long? newest = null;
        foreach (var entry in removed)
        {
            long time = HistoryHead.UnixMs(entry.Timestamp);
            if (newest is not { } current || time > current) newest = time;
        }
        if (newest is not { } raised) return existing;
        return existing is { } old && old > raised ? old : raised;
    }
}
