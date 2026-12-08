using System.Security.Cryptography;
using System.Text.Json;
using ClipboardDaemon.Crypto;
using ClipboardDaemon.Networking;
using ClipboardDaemon.Storage;
using Xunit;

namespace ClipLink.EngineTests;

// What the engine spares older peers, by their handshake caps (see PeerSync):
// a peer without "history-100" gets heads of 25 keys above its floor, and one
// without "big-files" is never offered a file over 1 GiB.
[Collection("engine log")]
public class CompatEngineTests
{
    // What a 2.2.x build says: version 2, "file-ack" only.
    private static readonly string[] OldCaps = { HandshakeMessage.FileAckCap };

    public CompatEngineTests() => LogTap.Start();

    private static List<string> Keys(IEnumerable<ClipboardEntry> entries) => entries.Select(entry => entry.Key()).ToList();

    private static async Task<HistoryHead.SyncHead> HeadOn(RawPeer peer) =>
        HistoryHead.ParseSync(Assert.Single(await peer.WaitForAsync("history_head", 1)).Payload)!;

    // ---- history-100 ----

    [Fact]
    public async Task A_legacy_25_peers_clear_all_does_not_bring_older_items_back_even_after_a_restart()
    {
        using var node = new TestNode("legacy");
        var history = Enumerable.Range(1, 40).Select(n => node.Make($"item {n}", n)).ToArray();
        node.SeedHistory(history);
        node.Start();
        using var old = new RawPeer("old");
        node.Trust(old.Id);

        await old.ConnectAsync(node, caps: OldCaps);
        var first = await HeadOn(old);
        var newest25 = history.Reverse().Take(25).ToList();
        Assert.Equal(Keys(newest25), first.Keys);
        Assert.Equal(25, first.Times!.Count);

        // Clear all there: its delete names only its own 25.
        await old.SendAsync("delete", JsonSerializer.Serialize(new KeysMessage(Keys(newest25))));
        Assert.True(await Wait.Until(() => node.Texts.Count == 15));
        old.Close();

        // Its next head offers none of the 15 older ones.
        using var again = new RawPeer(old);
        await again.ConnectAsync(node, caps: OldCaps);
        Assert.Empty((await HeadOn(again)).Keys);
        again.Close();

        // Nor after a restart.
        node.Start();
        using var afterRestart = new RawPeer(old);
        await afterRestart.ConnectAsync(node, caps: OldCaps);
        var head = await HeadOn(afterRestart);
        Assert.Empty(head.Keys);
        Assert.Empty(head.Times!);

        // Something newer still goes to it.
        var newer = afterRestart.Make("newer", 50);
        await afterRestart.SendAsync("entry", JsonSerializer.Serialize(newer));
        Assert.True(await Wait.Until(() => node.Has(newer)));
        afterRestart.Close();
        using var later = new RawPeer(old);
        await later.ConnectAsync(node, caps: OldCaps);
        Assert.Equal(new[] { newer.Key() }, (await HeadOn(later)).Keys);
    }

    [Fact]
    public async Task A_legacy_25_peers_head_tombstones_raise_its_floor_too()
    {
        using var node = new TestNode("tomb");
        var history = Enumerable.Range(1, 30).Select(n => node.Make($"item {n}", n)).ToArray();
        node.SeedHistory(history);
        node.Start();
        using var old = new RawPeer("old");
        node.Trust(old.Id);

        await old.ConnectAsync(node, caps: OldCaps);
        await HeadOn(old);
        await old.SendHeadAsync(new List<ClipboardEntry>(), history[29].Key());
        Assert.True(await Wait.Until(() => node.Texts.Count == 29));
        old.Close();

        using var again = new RawPeer(old);
        await again.ConnectAsync(node, caps: OldCaps);
        Assert.Empty((await HeadOn(again)).Keys);
    }

    [Fact]
    public async Task A_peer_with_history_100_gets_every_key_and_once_it_has_updated_its_floor_is_dropped()
    {
        using var node = new TestNode("upd");
        var history = Enumerable.Range(1, 60).Select(n => node.Make($"item {n}", n)).ToArray();
        node.SeedHistory(history);
        node.Start();
        using var old = new RawPeer("old");
        node.Trust(old.Id);

        await old.ConnectAsync(node, caps: OldCaps);
        Assert.Equal(25, (await HeadOn(old)).Keys.Count);
        await old.SendAsync("delete", JsonSerializer.Serialize(new KeysMessage(new List<string> { history[59].Key() })));
        Assert.True(await Wait.Until(() => node.Texts.Count == 59));
        old.Close();

        // Updated: the whole head, and (once its session proves itself) no floor.
        using var updated = new RawPeer(old);
        await updated.ConnectAsync(node);
        Assert.Equal(Keys(history.Take(59).Reverse()), (await HeadOn(updated)).Keys);
        await updated.SendHeadAsync(new List<ClipboardEntry>());
        Assert.True(await Wait.Until(() => LogTap.Contains("keeps 100 items now: its floor is dropped")));
        updated.Close();

        // Downgraded again: the newest 25 once more.
        using var downgraded = new RawPeer(old);
        await downgraded.ConnectAsync(node, caps: OldCaps);
        Assert.Equal(Keys(history.Take(59).Reverse().Take(25)), (await HeadOn(downgraded)).Keys);
    }

    // ---- big-files ----

    [Fact]
    public async Task A_file_over_1_GiB_is_left_out_of_heads_and_answers_and_never_streamed_to_a_peer_without_big_files()
    {
        using var node = new TestNode("big");
        byte[] data = RandomNumberGenerator.GetBytes(1000);
        string hash = Convert.ToHexString(SHA256.HashData(data)).ToLowerInvariant();
        // Its entry says 3 GiB: what counts is the signed size.
        var big = SigningService.Sign(new ClipboardEntry(JsonSerializer.Serialize(new FilePayload("big.iso", hash, 3L << 30)), "file", node.Id, TestData.Base.AddMinutes(2)), node.Identity);
        var text = node.Make("small", 1);
        node.SeedHistory(text, big);
        var store = new FileStore(node.Label);
        File.WriteAllBytes(store.GetPath(hash), data);
        node.Start();
        using var old = new RawPeer("old");
        using var current = new RawPeer("new");
        node.Trust(old.Id);
        node.Trust(current.Id);

        await old.ConnectAsync(node, caps: OldCaps);
        await current.ConnectAsync(node);
        Assert.Equal(new[] { text.Key() }, (await HeadOn(old)).Keys);
        Assert.Equal(new[] { big.Key(), text.Key() }, (await HeadOn(current)).Keys);

        // Asked for anyway (it heard of it elsewhere): left out of the answer.
        await old.SendAsync("history_request", JsonSerializer.Serialize(new KeysMessage(new List<string> { big.Key(), text.Key() })));
        var answer = JsonSerializer.Deserialize<List<ClipboardEntry>>(Assert.Single(await old.WaitForAsync("history_batch", 1)).Payload)!;
        Assert.Equal(new[] { text.Key() }, Keys(answer));

        // Its bytes are never streamed to it - but are to a peer that takes them.
        await old.SendAsync("file_request", JsonSerializer.Serialize(new FileRequestMessage(hash)));
        await current.SendAsync("file_request", JsonSerializer.Serialize(new FileRequestMessage(hash)));
        Assert.True(await Wait.Until(() => current.Received("file_chunk").Count >= 1));
        await Wait.Quiet();
        Assert.Empty(old.Received("file_chunk"));
        Assert.True(LogTap.Contains($"[file] not sending {hash[..12]}... to"));
    }
}
