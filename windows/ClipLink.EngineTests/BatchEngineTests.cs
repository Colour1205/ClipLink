using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Nodes;
using ClipboardDaemon.Clipboard;
using ClipboardDaemon.Crypto;
using ClipboardDaemon.Identity;
using ClipboardDaemon.Networking;
using ClipboardDaemon.Storage;
using Xunit;

namespace ClipLink.EngineTests;

// Several items sent by one action on a phone (an optional, unsigned "Batch"
// on each entry) go on this PC's clipboard in ONE write, with the real
// engine: files whose bytes come in any order, pictures, texts, a member that
// never comes, a copy made here meanwhile, a member deleted meanwhile - and
// entries without a batch, or with a broken one, exactly as before. Shares
// the log with the other engine tests, so these run one at a time with them.
[Collection("engine log")]
public partial class BatchEngineTests
{
    public BatchEngineTests()
    {
        LogTap.Start();
    }

    private static ClipboardSync Clipboard(TestNode node) => ClipboardSync.ByLabel[node.Label];

    private static async Task Registered(TestNode node, RawPeer peer) =>
        Assert.True(await Wait.Until(() => node.Engine!.GetConnections().Contains(peer.Id)));

    private static async Task<(TestNode node, RawPeer peer)> Connected(string name, TimeSpan? batchQuiet = null)
    {
        var node = new TestNode(name);
        node.Start(batchQuiet: batchQuiet);
        var peer = new RawPeer("p");
        node.Trust(peer.Id);
        await peer.ConnectAsync(node);
        await Registered(node, peer);
        return (node, peer);
    }

    private static int minute;

    private static ClipboardEntry Signed(RawPeer peer, string content, string type) =>
        SigningService.Sign(new ClipboardEntry(content, type, peer.Id, TestData.Base.AddMinutes(++minute)), peer.Identity);

    private static ClipboardEntry Text(RawPeer peer, string text) => Signed(peer, text, "text");

    // A file entry with a name of its own (received files share one folder), and its bytes.
    private static (ClipboardEntry entry, byte[] data, string name) File(RawPeer peer)
    {
        byte[] data = RandomNumberGenerator.GetBytes(1000);
        string hash = Convert.ToHexString(SHA256.HashData(data)).ToLowerInvariant();
        string name = $"zz-batch-{Guid.NewGuid():N}.bin";
        return (Signed(peer, JsonSerializer.Serialize(new FilePayload(name, hash, data.Length)), "file"), data, name);
    }

    private static ClipboardEntry Picture(RawPeer peer, out byte[] bytes)
    {
        bytes = RandomNumberGenerator.GetBytes(500);
        return Signed(peer, Convert.ToBase64String(bytes), "image");
    }

    // The members of one batch, tagged after signing (the tag isn't signed).
    private static List<ClipboardEntry> Batch(params ClipboardEntry[] entries) =>
        entries.Zip(BatchTag.For(entries.Length), (entry, tag) => entry with { Batch = tag }).ToList();

    private static Task Send(RawPeer peer, ClipboardEntry entry) => peer.SendAsync("entry", JsonSerializer.Serialize(entry, Wire.Json));

    private static Task SendBytes(RawPeer peer, byte[] data)
    {
        string hash = Convert.ToHexString(SHA256.HashData(data)).ToLowerInvariant();
        return peer.SendUtf8Async(Wire.Envelope("file_chunk", new FileChunkMessage(hash, 0, true, Convert.ToBase64String(data))));
    }

    private static void DeleteReceived(TestNode node)
    {
        foreach (var path in Clipboard(node).Groups.SelectMany(group => group.Paths))
        {
            try { System.IO.File.Delete(path); }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
        }
    }

    private static async Task<GroupWrite> OneGroup(TestNode node)
    {
        Assert.True(await Wait.Until(() => Clipboard(node).Groups.Count >= 1));
        await Wait.Quiet(300);
        return Assert.Single(Clipboard(node).Groups);
    }

    [Fact]
    public async Task Two_files_go_on_in_one_write_in_index_order_whichever_bytes_come_first()
    {
        var (node, peer) = await Connected("files");
        using var _n = node;
        using var _p = peer;
        try
        {
            var a = File(peer);
            var b = File(peer);
            var members = Batch(a.entry, b.entry);
            await Send(peer, members[0]);
            await Send(peer, members[1]);
            await peer.WaitForAsync("file_request", 2);

            await SendBytes(peer, b.data);
            Assert.True(await Wait.Until(() => node.Engine!.GetHistory().Count(item => item.IsAvailable) == 1));
            await Wait.Quiet(300);
            Assert.Empty(node.Applied);

            await SendBytes(peer, a.data);
            var group = await OneGroup(node);
            Assert.Equal(new[] { a.name, b.name }, group.Paths.Select(Path.GetFileName));
            Assert.Null(group.Text);
            Assert.Single(node.Applied);
            Assert.False(LogTap.Contains("stored, not applied"));
        }
        finally
        {
            DeleteReceived(node);
        }
    }

    [Fact]
    public async Task Two_pictures_go_on_as_two_files_and_one_picture_alone_as_before()
    {
        var (node, peer) = await Connected("pics");
        using var _n = node;
        using var _p = peer;
        var members = Batch(Picture(peer, out var first), Picture(peer, out var second));
        await Send(peer, members[1]);
        await Send(peer, members[0]);

        var group = await OneGroup(node);
        Assert.Equal(2, group.Paths.Count);
        Assert.Equal(first, System.IO.File.ReadAllBytes(group.Paths[0]));
        Assert.Equal(second, System.IO.File.ReadAllBytes(group.Paths[1]));
        Assert.Null(group.Text);
        Assert.DoesNotContain(Clipboard(node).Applied, applied => applied.Type == "image");

        var alone = Picture(peer, out _);
        await Send(peer, alone);
        Assert.True(await Wait.Until(() => Clipboard(node).Applied.Count == 2));
        Assert.Equal((alone.Content, "image"), Clipboard(node).Applied[^1]);
        Assert.Single(Clipboard(node).Groups);
    }

    [Fact]
    public async Task A_picture_and_a_file_keep_their_order()
    {
        var (node, peer) = await Connected("mixed");
        using var _n = node;
        using var _p = peer;
        try
        {
            var file = File(peer);
            var members = Batch(file.entry, Picture(peer, out var picture));
            await Send(peer, members[1]);
            await Send(peer, members[0]);
            await peer.WaitForAsync("file_request", 1);
            await SendBytes(peer, file.data);

            var group = await OneGroup(node);
            Assert.Equal(file.name, Path.GetFileName(group.Paths[0]));
            Assert.Equal(picture, System.IO.File.ReadAllBytes(group.Paths[1]));
        }
        finally
        {
            DeleteReceived(node);
        }
    }

    [Fact]
    public async Task Texts_are_joined_and_reading_them_back_is_an_echo()
    {
        var (node, peer) = await Connected("texts");
        using var _n = node;
        using var _p = peer;
        var members = Batch(Text(peer, "one"), Text(peer, "two"));
        await Send(peer, members[0]);
        await Send(peer, members[1]);

        var group = await OneGroup(node);
        Assert.Equal("one\r\ntwo", group.Text);
        Assert.Empty(group.Paths);

        Clipboard(node).Copy("one\r\ntwo");
        Clipboard(node).Copy("two");
        await Wait.Quiet();
        Assert.Empty(peer.Received("entry"));
    }

    [Fact]
    public async Task Text_and_a_file_go_on_in_the_same_write()
    {
        var (node, peer) = await Connected("textfile");
        using var _n = node;
        using var _p = peer;
        try
        {
            var file = File(peer);
            var members = Batch(Text(peer, "caption"), file.entry);
            await Send(peer, members[0]);
            await Send(peer, members[1]);
            await peer.WaitForAsync("file_request", 1);
            await SendBytes(peer, file.data);

            var group = await OneGroup(node);
            Assert.Equal("caption", group.Text);
            Assert.Equal(file.name, Path.GetFileName(Assert.Single(group.Paths)));
            Assert.Single(node.Applied);
        }
        finally
        {
            DeleteReceived(node);
        }
    }

    [Fact]
    public async Task A_member_that_never_comes_is_given_up_on_after_the_quiet_time()
    {
        var (node, peer) = await Connected("missing", batchQuiet: TimeSpan.FromSeconds(1));
        using var _n = node;
        using var _p = peer;
        var members = Batch(Text(peer, "first"), Text(peer, "lost"), Text(peer, "third"));
        await Send(peer, members[0]);
        await Send(peer, members[2]);
        await Wait.Quiet(400);
        Assert.Empty(node.Applied);

        var group = await OneGroup(node);
        Assert.Equal("first\r\nthird", group.Text);
    }

    [Fact]
    public async Task A_copy_made_here_meanwhile_keeps_the_batch_off_the_clipboard_but_in_history()
    {
        var (node, peer) = await Connected("copied");
        using var _n = node;
        using var _p = peer;
        var members = Batch(Text(peer, "phone one"), Text(peer, "phone two"));
        await Send(peer, members[0]);
        Assert.True(await Wait.Until(() => node.Has(members[0])));
        // The batch is armed just after the entry is in history: let it be.
        await Wait.Quiet(300);
        Clipboard(node).Copy("copied here");
        await Send(peer, members[1]);

        Assert.True(await Wait.Until(() => node.Has(members[1])));
        Assert.True(await Wait.Until(() => LogTap.Contains("stored, not applied")));
        await Wait.Quiet();
        Assert.Empty(node.Applied);
        Assert.True(node.Has(members[0]));
    }

    [Fact]
    public async Task A_copy_made_here_is_remembered_after_clipLink_writes_over_it()
    {
        var (node, peer) = await Connected("copiedthenwritten");
        using var _n = node;
        using var _p = peer;
        var members = Batch(Text(peer, "batch one"), Text(peer, "batch two"));
        await Send(peer, members[0]);
        Assert.True(await Wait.Until(() => node.Has(members[0])));
        // The batch is armed just after the entry is in history: let it be.
        await Wait.Quiet(300);
        Clipboard(node).Copy("copied here");
        // ClipLink's own write after the copy: the clipboard's sequence is its own again.
        node.Engine!.CopyTextToClipboard("written by ClipLink");
        await Send(peer, members[1]);

        Assert.True(await Wait.Until(() => LogTap.Contains("stored, not applied")));
        await Wait.Quiet();
        Assert.Empty(Clipboard(node).Groups);
        Assert.Equal(("written by ClipLink", "text"), Assert.Single(Clipboard(node).Applied));
        Assert.True(node.Has(members[1]));
    }

    [Fact]
    public async Task Clearing_history_keeps_the_pictures_a_batch_put_on_the_clipboard()
    {
        var (node, peer) = await Connected("picsclear");
        using var _n = node;
        using var _p = peer;
        try
        {
            var members = Batch(Picture(peer, out _), Picture(peer, out _));
            await Send(peer, members[0]);
            await Send(peer, members[1]);
            var group = await OneGroup(node);
            Assert.Equal(group.Paths, group.ImageFiles);

            node.Engine!.ClearHistory();
            Assert.All(group.Paths, path => Assert.True(System.IO.File.Exists(path)));
        }
        finally
        {
            DeleteReceived(node);
        }
    }

    [Fact]
    public async Task A_member_deleted_meanwhile_is_left_out()
    {
        var (node, peer) = await Connected("deleted");
        using var _n = node;
        using var _p = peer;
        var members = Batch(Text(peer, "keep a"), Text(peer, "gone"), Text(peer, "keep b"));
        await Send(peer, members[0]);
        await Send(peer, members[1]);
        Assert.True(await Wait.Until(() => node.Has(members[1])));
        Assert.True(node.Engine!.DeleteHistoryEntry(members[1].Key()));
        await Send(peer, members[2]);

        var group = await OneGroup(node);
        Assert.Equal("keep a\r\nkeep b", group.Text);
    }

    [Fact]
    public async Task Entries_without_a_batch_or_with_one_member_left_are_applied_as_before()
    {
        var (node, peer) = await Connected("plain", batchQuiet: TimeSpan.FromSeconds(1));
        using var _n = node;
        using var _p = peer;
        var a = Text(peer, "plain a");
        var b = Text(peer, "plain b");
        await Send(peer, a);
        await Send(peer, b);
        Assert.True(await Wait.Until(() => node.Applied.Count == 2));
        Assert.Equal(new[] { "plain a", "plain b" }, node.Applied);

        // The rest of this one never comes: the one here goes on alone, as a text.
        var lone = Batch(Text(peer, "alone"), Text(peer, "never"))[0];
        await Send(peer, lone);
        Assert.True(await Wait.Until(() => node.Applied.Count == 3));
        Assert.Equal(("alone", "text"), Clipboard(node).Applied[^1]);
        Assert.Empty(Clipboard(node).Groups);
    }

    [Theory]
    [InlineData("{\"Id\":\"x\",\"Index\":0,\"Count\":1}")]
    [InlineData("{\"Id\":\"x\",\"Index\":0,\"Count\":101}")]
    [InlineData("{\"Id\":\"x\",\"Index\":2,\"Count\":2}")]
    [InlineData("{\"Id\":\"x\",\"Index\":-1,\"Count\":2}")]
    [InlineData("{\"Id\":\"\",\"Index\":0,\"Count\":2}")]
    [InlineData("{\"Id\":\"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\",\"Index\":0,\"Count\":2}")]
    [InlineData("{\"Id\":7,\"Index\":0,\"Count\":2}")]
    [InlineData("{\"Id\":\"x\",\"Index\":\"0\",\"Count\":2}")]
    [InlineData("{\"Id\":\"x\",\"Index\":0.5,\"Count\":2}")]
    [InlineData("{\"Id\":\"x\",\"Count\":2}")]
    [InlineData("[1,2]")]
    [InlineData("\"batch\"")]
    [InlineData("null")]
    public async Task A_broken_batch_is_no_batch_and_the_entry_is_still_taken(string batchJson)
    {
        var (node, peer) = await Connected("broken");
        using var _n = node;
        using var _p = peer;
        var entry = Text(peer, "broken batch");
        var json = JsonNode.Parse(JsonSerializer.Serialize(entry))!.AsObject();
        json["Batch"] = JsonNode.Parse(batchJson);
        await peer.SendAsync("entry", json.ToJsonString());

        Assert.True(await Wait.Until(() => node.Applied.Count == 1));
        Assert.Equal("broken batch", node.Applied[0]);
        Assert.True(node.Has(entry));
    }

    [Fact]
    public void The_batch_is_outside_the_signature_the_key_and_equality()
    {
        string label = TestData.NewLabel("sig");
        try
        {
            var identity = new DeviceIdentity(label);
            var entry = TestData.Entry(identity, "signed", 1);
            var tagged = entry with { Batch = new BatchTag("id", 0, 2) };
            Assert.True(SigningService.Verify(tagged, identity.GetPublicKey()));
            Assert.Equal(entry.Key(), tagged.Key());
            Assert.Equal(entry, tagged);
            Assert.Equal(entry.GetHashCode(), tagged.GetHashCode());
        }
        finally
        {
            TestData.Delete(label);
        }
    }

    [Fact]
    public async Task The_same_entry_with_and_without_a_batch_is_taken_once()
    {
        var (node, peer) = await Connected("dedupe");
        using var _n = node;
        using var _p = peer;
        var entry = Text(peer, "twice");
        await Send(peer, entry);
        Assert.True(await Wait.Until(() => node.Applied.Count == 1));
        await Send(peer, entry with { Batch = new BatchTag("again", 0, 2) });
        Assert.True(await Wait.Until(() => LogTap.Contains("already here")));
        Assert.Single(node.Engine!.GetHistory());
    }

    [Fact]
    public void A_batch_survives_saving_and_loading_history()
    {
        string label = TestData.NewLabel("histb");
        try
        {
            var identity = new DeviceIdentity(label);
            var fileStore = new FileStore(label);
            var history = new HistoryAccess(label, fileStore, new DeletedEntries(label));
            var tag = new BatchTag("abc", 1, 3);
            Assert.True(history.addToHistory(TestData.Entry(identity, "tagged", 1) with { Batch = tag }));
            Assert.True(history.addToHistory(TestData.Entry(identity, "untagged", 2)));
            history.Flush();

            var loaded = new HistoryAccess(label, fileStore, new DeletedEntries(label)).GetHistory();
            Assert.Equal(tag, loaded.Single(entry => entry.Content == "tagged").Batch);
            Assert.Null(loaded.Single(entry => entry.Content == "untagged").Batch);
            string text = System.IO.File.ReadAllText(Path.Combine(TestData.Dir, $"history{label}.json"));
            Assert.Single(System.Text.RegularExpressions.Regex.Matches(text, "\"Batch\""));
        }
        finally
        {
            TestData.Delete(label);
        }
    }

    [Fact]
    public async Task Files_copied_here_together_go_out_as_one_batch_and_one_alone_without()
    {
        var (node, peer) = await Connected("send");
        using var _n = node;
        using var _p = peer;
        string dir = Path.Combine(Path.GetTempPath(), "ClipLink", node.Label);
        Directory.CreateDirectory(dir);
        var files = Enumerable.Range(0, 3).Select(i =>
        {
            string path = Path.Combine(dir, $"copied {i}.bin");
            System.IO.File.WriteAllBytes(path, RandomNumberGenerator.GetBytes(100 + i));
            return (JsonSerializer.Serialize(LocalFiles.Describe(path, out _, out _)!), path);
        }).ToList();

        Clipboard(node).CopyFiles(files);
        var entries = (await peer.WaitForAsync("entry", 3)).Select(e => JsonSerializer.Deserialize<ClipboardEntry>(e.Payload)!).ToList();
        Assert.Equal(3, entries.Count);
        Assert.Single(entries.Select(entry => entry.Batch!.Id).Distinct());
        Assert.Equal(new[] { 0, 1, 2 }, entries.Select(entry => entry.Batch!.Index));
        Assert.All(entries, entry => Assert.Equal(3, entry.Batch!.Count));
        Assert.All(entries, entry => Assert.True(SigningService.Verify(entry, node.Id)));

        string single = Path.Combine(dir, "alone.bin");
        System.IO.File.WriteAllBytes(single, RandomNumberGenerator.GetBytes(77));
        Clipboard(node).CopyFiles(new[] { (JsonSerializer.Serialize(LocalFiles.Describe(single, out _, out _)!), single) });
        var all = await peer.WaitForAsync("entry", 4);
        Assert.Null(JsonSerializer.Deserialize<ClipboardEntry>(all[3].Payload)!.Batch);
    }
}
