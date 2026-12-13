using ClipboardDaemon.Ble;
using Xunit;
using static ClipLink.Tests.BleVectors;

namespace ClipLink.Tests;

// The peripheral's side of Ident (docs/ble-wire.md, sections 5 and 7), as this
// PC runs it when a phone dials: against the vectors, a stranger's C2, nothing
// sent before the central subscribed, and the 5 s deadline.
public class PeripheralIdentTests
{
    private static readonly System.Text.Json.JsonElement V = Get("ident");

    private static (BleStream Central, BleStream Peripheral) Pair()
    {
        var (central, peripheral) = MemoryPacketLink.Pair();
        return (new BleStream(central), new BleStream(peripheral));
    }

    private static List<PeerKey> Keys(params byte[][] keys) => keys.Select((key, i) => new PeerKey($"peer{i}", key)).ToList();

    private static async Task<byte[]> ReadAsync(Stream stream, int length)
    {
        byte[] bytes = new byte[length];
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        await stream.ReadExactlyAsync(bytes, timeout.Token);
        return bytes;
    }

    [Fact]
    public async Task With_np_pinned_the_central_bytes_give_the_peripheral_bytes()
    {
        var (central, peripheral) = Pair();
        var run = PeripheralIdent.RunAsync(peripheral, Task.CompletedTask, V.Hex("k_peripheral"), Keys(V.Hex("k_stranger"), V.Hex("k_central")),
            CancellationToken.None, nonce: () => V.Hex("np"));

        byte[] centralBytes = V.Hex("central_stream_bytes");
        await central.WriteAsync(centralBytes.AsMemory(0, BleIdent.C1Length));
        byte[] p1 = await ReadAsync(central, BleIdent.P1Length);
        await central.WriteAsync(centralBytes.AsMemory(BleIdent.C1Length));
        byte[] p2 = await ReadAsync(central, BleIdent.P2Length);

        Assert.Equal(V.Text("peripheral_stream_bytes"), ToHex([.. p1, .. p2]));
        Assert.Equal("peer1", await run);
    }

    [Fact]
    public async Task A_strangers_c2_identifies_nobody()
    {
        var (central, peripheral) = Pair();
        var run = PeripheralIdent.RunAsync(peripheral, Task.CompletedTask, V.Hex("k_peripheral"), Keys(V.Hex("k_central")),
            CancellationToken.None, nonce: () => V.Hex("np"));

        await central.WriteAsync(V.Hex("c1"));
        await ReadAsync(central, BleIdent.P1Length);
        await central.WriteAsync(V.Hex("c2_with_stranger_key"));

        Assert.Null(await run);
    }

    [Fact]
    public async Task Nothing_is_sent_before_the_central_subscribed()
    {
        var (centralLink, peripheralLink) = MemoryPacketLink.Pair();
        var central = new BleStream(centralLink);
        var subscribed = new TaskCompletionSource();
        var run = PeripheralIdent.RunAsync(new BleStream(peripheralLink), subscribed.Task, V.Hex("k_peripheral"), Keys(V.Hex("k_central")),
            CancellationToken.None, nonce: () => V.Hex("np"));

        await central.WriteAsync(V.Hex("c1"));
        await Task.Delay(200);
        Assert.Empty(peripheralLink.Written);

        subscribed.SetResult();
        Assert.Equal(V.Text("p1"), ToHex(await ReadAsync(central, BleIdent.P1Length)));
        await central.WriteAsync(V.Hex("c2"));
        Assert.Equal("peer0", await run);
    }

    [Fact]
    public async Task Ident_has_one_deadline_in_all()
    {
        var (central, peripheral) = Pair();
        var run = PeripheralIdent.RunAsync(peripheral, Task.CompletedTask, V.Hex("k_peripheral"), Keys(V.Hex("k_central")),
            CancellationToken.None, deadline: TimeSpan.FromMilliseconds(300));

        await central.WriteAsync(V.Hex("c1"));
        await ReadAsync(central, BleIdent.P1Length);
        // No C2: time runs out.

        Assert.Null(await run.WaitAsync(TimeSpan.FromSeconds(5)));
        Assert.Equal(TimeSpan.FromSeconds(5), PeripheralIdent.Deadline);
    }

    [Fact]
    public async Task A_wrong_first_message_identifies_nobody()
    {
        var (central, peripheral) = Pair();
        var run = PeripheralIdent.RunAsync(peripheral, Task.CompletedTask, V.Hex("k_peripheral"), Keys(V.Hex("k_central")), CancellationToken.None);

        await central.WriteAsync(V.Hex("c2").Concat(new byte[BleIdent.C1Length - BleIdent.C2Length]).ToArray());

        Assert.Null(await run.WaitAsync(TimeSpan.FromSeconds(5)));
    }
}
