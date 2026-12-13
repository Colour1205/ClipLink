using System.Text;
using ClipboardDaemon.Ble;
using Xunit;
using static ClipLink.Tests.BleVectors;

namespace ClipLink.Tests;

// BleStream: bytes over the segment layer both ways, its closes, and the
// central's Ident on it (docs/ble-wire.md, sections 5 and 6).
public class BleStreamTests
{
    private static async Task<byte[]> Read(Stream stream, int length)
    {
        byte[] buffer = new byte[length];
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        await stream.ReadExactlyAsync(buffer, timeout.Token);
        return buffer;
    }

    [Fact]
    public async Task Bytes_cross_in_packets_of_v_and_arrive_whole()
    {
        var (central, peripheral) = MemoryPacketLink.Pair();
        using var up = new BleStream(central);
        using var down = new BleStream(peripheral);
        byte[] data = Encoding.UTF8.GetBytes(new string('x', 1000) + "\n");

        await up.WriteAsync(data);

        Assert.Equal(data, await Read(down, data.Length));
        Assert.All(central.Written, packet => Assert.True(packet.Length <= 20));
        Assert.Equal(Enumerable.Range(0, central.Written.Count).Select(i => i % 64), central.Written.Select(packet => (int)packet[0]));
    }

    [Fact]
    public async Task The_line_vector_is_cut_as_the_spec_says()
    {
        var vector = Get("segments").GetProperty("encode").EnumerateArray()
            .First(item => item.GetProperty("name").GetString() == "line_v20");
        var (central, peripheral) = MemoryPacketLink.Pair();
        using var up = new BleStream(central);
        using var down = new BleStream(peripheral);

        await up.WriteAsync(vector.Hex("data"));

        Assert.Equal(vector.GetProperty("packets").EnumerateArray().Select(packet => packet.GetString()), central.Written.Select(ToHex));
    }

    [Fact]
    public async Task V_is_read_again_before_each_packet()
    {
        var (central, peripheral) = MemoryPacketLink.Pair();
        using var up = new BleStream(central);
        using var down = new BleStream(peripheral);
        central.ValueMax = 512;
        await up.WriteAsync(new byte[600]);
        Assert.Equal([512, 90], central.Written.Select(packet => packet.Length));
    }

    [Fact]
    public async Task A_bad_packet_sends_close_and_ends_the_stream()
    {
        var (central, peripheral) = MemoryPacketLink.Pair();
        using var down = new BleStream(peripheral);
        var ended = new TaskCompletionSource<StreamClose>();
        down.Ended += close => ended.TrySetResult(close);

        peripheral.Receive([]);

        var close = await ended.Task.WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(new StreamClose(ByPeer: false, (byte)CloseReason.BadPacket), close);
        Assert.True(await WaitFor(() => peripheral.IsDisposed));
        Assert.Equal("8005", ToHex(peripheral.Written.Single()));
        Assert.Equal(0, await down.ReadAsync(new byte[1]));
    }

    [Fact]
    public async Task Bytes_before_a_peer_close_stay_readable()
    {
        var (central, peripheral) = MemoryPacketLink.Pair();
        using var down = new BleStream(peripheral);
        peripheral.Receive(SegmentCodec.Data(0, "hi"u8));
        peripheral.Receive(SegmentCodec.Close(CloseReason.Normal));

        Assert.Equal("hi"u8.ToArray(), await Read(down, 2));
        Assert.Equal(0, await down.ReadAsync(new byte[1]));
        Assert.True(down.EndedWith!.Value.ByPeer);
        Assert.Empty(peripheral.Written); // no CLOSE back
    }

    [Fact]
    public async Task A_dropped_link_ends_the_stream_and_writes_fail()
    {
        var (central, peripheral) = MemoryPacketLink.Pair();
        using var up = new BleStream(central);
        peripheral.Dispose();

        Assert.Equal(0, await up.ReadAsync(new byte[1]));
        await Assert.ThrowsAsync<IOException>(async () => await up.WriteAsync(new byte[1]));
    }

    [Fact]
    public async Task Closing_sends_the_reason()
    {
        var (central, peripheral) = MemoryPacketLink.Pair();
        var up = new BleStream(central);
        using var down = new BleStream(peripheral);
        up.Close(CloseReason.Ident);

        Assert.True(await WaitFor(() => down.HasEnded));
        Assert.Equal(new StreamClose(ByPeer: true, (byte)CloseReason.Ident), down.EndedWith);
    }

    [Fact]
    public async Task Central_ident_finds_the_peer_whose_key_signed_p1()
    {
        var ident = Get("ident");
        byte[] kp = ident.Hex("k_peripheral"), kc = ident.Hex("k_central"), stranger = ident.Hex("k_stranger");
        var (central, peripheral) = MemoryPacketLink.Pair();
        using var up = new BleStream(central);
        using var down = new BleStream(peripheral);
        var peripheralSide = PeripheralIdent(down, kp, kc);

        string? found = await CentralIdent.RunAsync(up, kc, [new PeerKey("someone", stranger), new PeerKey("phone", kp)], CancellationToken.None);

        Assert.Equal("phone", found);
        Assert.True(await peripheralSide);
    }

    [Fact]
    public async Task Central_ident_fails_when_no_key_signed_p1()
    {
        var ident = Get("ident");
        var (central, peripheral) = MemoryPacketLink.Pair();
        using var up = new BleStream(central);
        using var down = new BleStream(peripheral);
        _ = PeripheralIdent(down, ident.Hex("k_stranger"), ident.Hex("k_central"));

        Assert.Null(await CentralIdent.RunAsync(up, ident.Hex("k_central"), [new PeerKey("phone", ident.Hex("k_peripheral"))], CancellationToken.None));
    }

    [Fact]
    public async Task Central_ident_fails_when_the_stream_ends()
    {
        var ident = Get("ident");
        var (central, peripheral) = MemoryPacketLink.Pair();
        using var up = new BleStream(central);
        peripheral.Dispose();

        Assert.Null(await CentralIdent.RunAsync(up, ident.Hex("k_central"), [new PeerKey("phone", ident.Hex("k_peripheral"))], CancellationToken.None));
    }

    // The peripheral's side, as a phone runs it: true when C2 was signed with kc.
    internal static async Task<bool> PeripheralIdent(Stream stream, byte[] kp, byte[] kc)
    {
        byte[]? nc = BleIdent.ReadC1(await Read(stream, BleIdent.C1Length));
        if (nc == null) return false;
        byte[] np = BleIdent.NewNonce();
        await stream.WriteAsync(BleIdent.P1(kp, nc, np));
        byte[] c2 = await Read(stream, BleIdent.C2Length);
        if (BleIdent.MatchC2(c2, nc, np, [kc]) != 0) return false;
        await stream.WriteAsync(BleIdent.P2());
        return true;
    }

    private static async Task<bool> WaitFor(Func<bool> condition)
    {
        for (int i = 0; i < 200 && !condition(); i++) await Task.Delay(10);
        return condition();
    }
}
