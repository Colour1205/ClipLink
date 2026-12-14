using System.Text.Json;
using ClipboardDaemon.Storage;
using Xunit;

namespace ClipLink.Tests;

// What an older peer is sent (PeerSync): a peer without "history-100" gets a
// head of at most 25 keys above its floor, and one without "big-files" is
// never offered a file over 1 GiB.
public class PeerSyncTests
{
    private static readonly DateTime Start = new(2026, 10, 1, 12, 0, 0, DateTimeKind.Utc);

    // Entry n is made n minutes after Start; its Key() is "sig-n".
    private static ClipboardEntry Entry(int n) => new($"text {n}", "text", "PEER", Start.AddMinutes(n), $"sig-{n}");

    private static ClipboardEntry FileEntry(int n, long size) =>
        new(JsonSerializer.Serialize(new FilePayload($"f{n}.bin", new string('A', 64), size)), "file", "PEER", Start.AddMinutes(n), $"sig-{n}");

    private static long Ms(int n) => HistoryHead.UnixMs(Start.AddMinutes(n));

    private static List<ClipboardEntry> History(int count) => Enumerable.Range(1, count).Select(Entry).ToList();

    private static string[] Keys(params int[] numbers) => numbers.Select(n => $"sig-{n}").ToArray();

    [Fact]
    public void A_peer_with_history_100_gets_the_newest_100_keys_with_their_times()
    {
        var head = new PeerSync(Legacy25: false, BigFiles: true).Head(History(120), new[] { "gone" });

        Assert.Equal(100, head.Keys.Count);
        Assert.Equal("sig-120", head.Keys[0]);
        Assert.Equal("sig-21", head.Keys[^1]);
        Assert.Equal(Ms(120), head.Times![0]);
        Assert.Equal(new[] { "gone" }, head.Deleted);
    }

    [Fact]
    public void A_delta_head_lists_only_the_newest_max_keys()
    {
        var head = new PeerSync(Legacy25: false, BigFiles: true).Head(History(120), new[] { "gone" }, maxKeys: 20);
        Assert.Equal(Enumerable.Range(101, 20).Reverse().Select(n => $"sig-{n}"), head.Keys);
        Assert.Equal(20, head.Times!.Count);
        // A legacy-25 peer is never sent more than 25, whatever is asked.
        Assert.Equal(25, new PeerSync(Legacy25: true, BigFiles: true).Head(History(120), [], maxKeys: 60).Keys.Count);
    }

    [Fact]
    public void A_legacy_25_peer_gets_the_newest_25_keys_with_their_times()
    {
        var head = new PeerSync(Legacy25: true, BigFiles: true).Head(History(100), Array.Empty<string>());

        Assert.Equal(Enumerable.Range(76, 25).Reverse().Select(n => $"sig-{n}"), head.Keys);
        Assert.Equal(Enumerable.Range(76, 25).Reverse().Select(Ms), head.Times!);
    }

    [Fact]
    public void A_legacy_25_peers_head_leaves_out_everything_at_or_before_its_floor_then_cuts_to_25()
    {
        // It cleared items 76-100 there; they are gone here, and the floor is 100's time.
        var history = History(75).Concat(Enumerable.Range(101, 3).Select(Entry)).ToList();

        var head = new PeerSync(Legacy25: true, BigFiles: true, Floor: Ms(100)).Head(history, Array.Empty<string>());

        // Not items 51-75, which its Clear all would otherwise bring back.
        Assert.Equal(Keys(103, 102, 101), head.Keys);
        Assert.Equal(new[] { Ms(103), Ms(102), Ms(101) }, head.Times!);
    }

    [Fact]
    public void An_entry_exactly_at_the_floor_is_left_out()
    {
        var head = new PeerSync(Legacy25: true, BigFiles: true, Floor: Ms(5)).Head(History(6), Array.Empty<string>());

        Assert.Equal(Keys(6), head.Keys);
    }

    [Fact]
    public void A_floor_means_nothing_to_a_peer_with_history_100()
    {
        var head = new PeerSync(Legacy25: false, BigFiles: true, Floor: Ms(5)).Head(History(6), Array.Empty<string>());

        Assert.Equal(Keys(6, 5, 4, 3, 2, 1), head.Keys);
    }

    [Fact]
    public void A_file_over_1_GiB_is_left_out_of_heads_to_a_peer_without_big_files()
    {
        var history = new List<ClipboardEntry> { Entry(1), FileEntry(2, PeerSync.LegacyMaxFileBytes + 1), FileEntry(3, PeerSync.LegacyMaxFileBytes) };

        var old = new PeerSync(Legacy25: false, BigFiles: false).Head(history, Array.Empty<string>());
        var updated = new PeerSync(Legacy25: false, BigFiles: true).Head(history, Array.Empty<string>());

        Assert.Equal(Keys(3, 1), old.Keys); // exactly 1 GiB is still fine
        Assert.Equal(new[] { Ms(3), Ms(1) }, old.Times!);
        Assert.Equal(Keys(3, 2, 1), updated.Keys);
    }

    [Fact]
    public void Only_a_file_over_1_GiB_is_big()
    {
        Assert.False(PeerSync.IsBigFile(1L << 30));
        Assert.True(PeerSync.IsBigFile((1L << 30) + 1));
        Assert.False(PeerSync.IsBig(Entry(1)));
        Assert.False(PeerSync.IsBig(FileEntry(1, 1L << 30)));
        Assert.True(PeerSync.IsBig(FileEntry(1, 3L << 30)));
        Assert.False(PeerSync.IsBig(new ClipboardEntry("not json", "file", "PEER", Start, "sig")));

        var big = FileEntry(1, 3L << 30);
        Assert.False(new PeerSync(Legacy25: false, BigFiles: false).Takes(big));
        Assert.True(new PeerSync(Legacy25: true, BigFiles: true).Takes(big));
        Assert.True(new PeerSync(Legacy25: false, BigFiles: false).Takes(Entry(2)));
    }

    [Fact]
    public void The_floor_rises_to_the_newest_removed_time_and_never_falls()
    {
        Assert.Null(PeerSync.RaiseFloor(null, Array.Empty<ClipboardEntry>()));
        Assert.Equal(Ms(9), PeerSync.RaiseFloor(Ms(9), Array.Empty<ClipboardEntry>()));
        Assert.Equal(Ms(7), PeerSync.RaiseFloor(null, new[] { Entry(3), Entry(7), Entry(5) }));
        Assert.Equal(Ms(9), PeerSync.RaiseFloor(Ms(9), new[] { Entry(3), Entry(7) }));
        Assert.Equal(Ms(12), PeerSync.RaiseFloor(Ms(9), new[] { Entry(12) }));
    }
}
