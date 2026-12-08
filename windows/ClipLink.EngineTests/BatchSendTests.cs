using System.Reflection;
using System.Security.Cryptography;
using System.Text.Json;
using ClipboardDaemon.Crypto;
using ClipboardDaemon.Engine;
using ClipboardDaemon.Storage;
using Xunit;

namespace ClipLink.EngineTests;

// "Share to ClipLink" with several files sends them as one batch (as a
// multi-file copy does), and a batch member that turns up once the engine
// is stopping leaves no timer behind.
[Collection("engine log")]
public class BatchSendTests
{
    public BatchSendTests()
    {
        LogTap.Start();
    }

    private static async Task<(TestNode node, RawPeer peer)> Connected(string name)
    {
        var node = new TestNode(name);
        node.Start();
        var peer = new RawPeer("p");
        node.Trust(peer.Id);
        await peer.ConnectAsync(node);
        Assert.True(await Wait.Until(() => node.Engine!.GetConnections().Contains(peer.Id)));
        return (node, peer);
    }

    private static string NewFile(string dir, string name, int size)
    {
        string path = Path.Combine(dir, name);
        File.WriteAllBytes(path, RandomNumberGenerator.GetBytes(size));
        return path;
    }

    [Fact]
    public async Task Files_shared_together_go_out_as_one_batch_and_one_alone_without()
    {
        var (node, peer) = await Connected("sharebatch");
        using var _n = node;
        using var _p = peer;
        string dir = Path.Combine(Path.GetTempPath(), "ClipLink", node.Label);
        Directory.CreateDirectory(dir);
        try
        {
            var paths = Enumerable.Range(0, 3).Select(i => NewFile(dir, $"shared {i}.bin", 100 + i)).ToList();
            var result = await node.Engine!.ShareFilesAsync(paths);
            Assert.Equal(3, result.Shared.Count);

            var entries = (await peer.WaitForAsync("entry", 3)).Select(e => JsonSerializer.Deserialize<ClipboardEntry>(e.Payload)!).ToList();
            Assert.Single(entries.Select(entry => entry.Batch!.Id).Distinct());
            Assert.Equal(new[] { 0, 1, 2 }, entries.Select(entry => entry.Batch!.Index));
            Assert.All(entries, entry => Assert.Equal(3, entry.Batch!.Count));
            Assert.All(entries, entry => Assert.True(SigningService.Verify(entry, node.Id)));

            await node.Engine!.ShareFilesAsync(new[] { NewFile(dir, "alone.bin", 77) });
            var all = await peer.WaitForAsync("entry", 4);
            Assert.Null(JsonSerializer.Deserialize<ClipboardEntry>(all[3].Payload)!.Batch);
        }
        finally
        {
            try { Directory.Delete(dir, recursive: true); }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
        }
    }

    [Fact]
    public void A_batch_member_after_stop_makes_no_timer()
    {
        using var node = new TestNode("batchstop");
        var engine = node.Start();
        engine.Stop();
        var member = node.Make("late", 0) with { Batch = new BatchTag("late", 0, 2) };

        typeof(ClipLinkEngine).GetMethod("CollectBatchMember", BindingFlags.Instance | BindingFlags.NonPublic)!
            .Invoke(engine, new object[] { member });

        var timer = typeof(ClipLinkEngine).GetField("batchTimer", BindingFlags.Instance | BindingFlags.NonPublic)!.GetValue(engine);
        Assert.Null(timer);
    }
}
