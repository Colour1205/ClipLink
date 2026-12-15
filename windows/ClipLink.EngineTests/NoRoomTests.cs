using System.Security.Cryptography;
using ClipboardDaemon.Networking;
using ClipboardDaemon.Storage;
using Xunit;

namespace ClipLink.EngineTests;

// A stream turned away for disk space (IncomingFiles.Outcome.NoRoom): the rest
// of that sender's stream is let go of as NoRoomTail, so the engine doesn't
// ask for the file again and make the sender stream it in full once more.
public class NoRoomTests
{
    private const int Size = 1000;

    private sealed class Rig : IDisposable
    {
        private readonly string label = TestData.NewLabel("noroom");
        public readonly byte[] Data = RandomNumberGenerator.GetBytes(Size);
        public readonly string Hash;
        public long Free = DiskRoom.MinFreeBytes + Size - 1; // one byte short
        public readonly FileStore Store;
        public readonly IncomingFiles Incoming;

        public Rig()
        {
            Store = new FileStore(label);
            Hash = Convert.ToHexString(SHA256.HashData(Data));
            Incoming = new IncomingFiles(Store, asked => asked == Hash ? Size : null, () => Free);
        }

        public IncomingFiles.Result Chunk(object owner, int index, bool isLast) =>
            Incoming.Receive(owner, new FileChunkMessage(Hash, index, isLast, ""), Data[(index * 100)..((index + 1) * 100)]);

        public void Dispose() => TestData.Delete(label);
    }

    [Fact]
    public void The_rest_of_a_stream_refused_for_room_is_a_no_room_tail_until_its_last_chunk()
    {
        using var rig = new Rig();
        var owner = new object();

        Assert.Equal(IncomingFiles.Outcome.NoRoom, rig.Chunk(owner, 0, false).Outcome);
        Assert.Equal(IncomingFiles.Outcome.NoRoomTail, rig.Chunk(owner, 1, false).Outcome);
        Assert.Equal(IncomingFiles.Outcome.NoRoomTail, rig.Chunk(owner, 2, true).Outcome);
        // Its stream is over: what comes after is an ordinary unseen stream.
        Assert.Equal(IncomingFiles.Outcome.Ignored, rig.Chunk(owner, 3, false).Outcome);
        Assert.False(rig.Incoming.IsReceiving(rig.Hash));
        Assert.False(rig.Store.Exists(rig.Hash));
    }

    [Fact]
    public void A_tail_the_engine_does_not_decode_is_told_apart_the_same_way()
    {
        using var rig = new Rig();
        var owner = new object();
        Assert.Equal(IncomingFiles.Outcome.NoRoom, rig.Chunk(owner, 0, false).Outcome);

        Assert.True(rig.Incoming.WouldIgnore(owner, rig.Hash, 1));
        Assert.True(rig.Incoming.IsNoRoomTail(owner, rig.Hash, 1, isLast: false));
        Assert.True(rig.Incoming.IsNoRoomTail(owner, rig.Hash, 2, isLast: true));
        Assert.False(rig.Incoming.IsNoRoomTail(owner, rig.Hash, 3, isLast: true));
    }

    [Fact]
    public void Only_that_senders_stream_is_a_tail_and_chunk_0_decides_afresh()
    {
        using var rig = new Rig();
        var refused = new object();
        var other = new object();
        Assert.Equal(IncomingFiles.Outcome.NoRoom, rig.Chunk(refused, 0, false).Outcome);

        Assert.False(rig.Incoming.IsNoRoomTail(other, rig.Hash, 1, isLast: true));

        // Started over with room now: stored.
        rig.Free = DiskRoom.MinFreeBytes + Size;
        Assert.Equal(IncomingFiles.Outcome.Written, rig.Chunk(refused, 0, false).Outcome);
        for (int i = 1; i < 9; i++) Assert.Equal(IncomingFiles.Outcome.Written, rig.Chunk(refused, i, false).Outcome);
        Assert.Equal(IncomingFiles.Outcome.Stored, rig.Chunk(refused, 9, true).Outcome);
    }

    [Fact]
    public void A_sender_whose_link_is_gone_leaves_no_tail_behind()
    {
        using var rig = new Rig();
        var owner = new object();
        Assert.Equal(IncomingFiles.Outcome.NoRoom, rig.Chunk(owner, 0, false).Outcome);

        rig.Incoming.AbandonAll(owner);

        Assert.False(rig.Incoming.IsNoRoomTail(owner, rig.Hash, 1, isLast: false));
    }

    [Fact]
    public void A_one_chunk_stream_refused_for_room_leaves_no_tail()
    {
        using var rig = new Rig();
        var owner = new object();

        var result = rig.Incoming.Receive(owner, new FileChunkMessage(rig.Hash, 0, true, ""), rig.Data);

        Assert.Equal(IncomingFiles.Outcome.NoRoom, result.Outcome);
        Assert.Contains("disk space", result.Reason!);
        Assert.False(rig.Incoming.IsNoRoomTail(owner, rig.Hash, 1, isLast: false));
    }
}
