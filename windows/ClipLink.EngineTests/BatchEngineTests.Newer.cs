using ClipboardDaemon.Storage;
using Xunit;

namespace ClipLink.EngineTests;

// A batch never overwrites something newer that ClipLink itself put on the
// clipboard meanwhile, and the clipboard holding a batch doesn't hold any
// one member of it: that member received alone is still written.
public partial class BatchEngineTests
{
    [Fact]
    public async Task An_item_applied_while_a_batch_waits_for_bytes_keeps_the_batch_off_the_clipboard()
    {
        var (node, peer) = await Connected("newerapplied");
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

            await Send(peer, Text(peer, "newer text"));
            Assert.True(await Wait.Until(() => node.Applied.Count == 1));

            await SendBytes(peer, a.data);
            await SendBytes(peer, b.data);
            Assert.True(await Wait.Until(() => LogTap.Contains("stored, not applied")));
            await Wait.Quiet(300);
            Assert.Empty(Clipboard(node).Groups);
            Assert.Equal(("newer text", "text"), Assert.Single(Clipboard(node).Applied));
            Assert.True(node.Has(members[0]) && node.Has(members[1]));
        }
        finally
        {
            DeleteReceived(node);
        }
    }

    [Fact]
    public async Task A_batch_that_finishes_after_a_newer_batch_is_only_stored()
    {
        var (node, peer) = await Connected("twobatches");
        using var _n = node;
        using var _p = peer;
        try
        {
            var a = File(peer);
            var b = File(peer);
            var older = Batch(a.entry, b.entry);
            await Send(peer, older[0]);
            await Send(peer, older[1]);
            await peer.WaitForAsync("file_request", 2);

            var newer = Batch(Text(peer, "newer one"), Text(peer, "newer two"));
            await Send(peer, newer[0]);
            await Send(peer, newer[1]);
            Assert.Equal("newer one\r\nnewer two", (await OneGroup(node)).Text);

            await SendBytes(peer, a.data);
            await SendBytes(peer, b.data);
            Assert.True(await Wait.Until(() => LogTap.Contains("stored, not applied")));
            await Wait.Quiet(300);
            Assert.Equal("newer one\r\nnewer two", Assert.Single(Clipboard(node).Groups).Text);
        }
        finally
        {
            DeleteReceived(node);
        }
    }

    [Fact]
    public async Task One_file_of_a_batch_received_alone_is_written_alone()
    {
        var (node, peer) = await Connected("onefileagain");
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
            await SendBytes(peer, a.data);
            await SendBytes(peer, b.data);
            await OneGroup(node);

            var again = Signed(peer, a.entry.Content, "file");
            await Send(peer, again);
            Assert.True(await Wait.Until(() => Clipboard(node).Applied.Count == 2));
            Assert.Equal((a.entry.Content, "file"), Clipboard(node).Applied[^1]);
            Assert.False(LogTap.Contains("is what the clipboard already holds"));
        }
        finally
        {
            DeleteReceived(node);
        }
    }

    [Fact]
    public async Task One_text_of_a_batch_received_alone_is_written_alone_but_the_joined_text_is_held()
    {
        var (node, peer) = await Connected("onetextagain");
        using var _n = node;
        using var _p = peer;
        var members = Batch(Text(peer, "first"), Text(peer, "second"));
        await Send(peer, members[0]);
        await Send(peer, members[1]);
        await OneGroup(node);

        await Send(peer, Text(peer, "first"));
        Assert.True(await Wait.Until(() => Clipboard(node).Applied.Count == 2));
        Assert.Equal(("first", "text"), Clipboard(node).Applied[^1]);

        var batchAgain = Batch(Text(peer, "x"), Text(peer, "y"));
        await Send(peer, batchAgain[0]);
        await Send(peer, batchAgain[1]);
        Assert.True(await Wait.Until(() => Clipboard(node).Groups.Count == 2));
        await Send(peer, Text(peer, "x\r\ny"));
        Assert.True(await Wait.Until(() => LogTap.Contains("is what the clipboard already holds")));
        Assert.Equal(3, Clipboard(node).Applied.Count);
    }
}
