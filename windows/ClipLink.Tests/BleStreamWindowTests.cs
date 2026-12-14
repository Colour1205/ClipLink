using ClipboardDaemon.Ble;
using Xunit;

namespace ClipLink.Tests;

// BleStream with more than one packet in flight (IBlePacketLink.MaxInFlight):
// how the PC sends notifications (docs/ble-wire.md, section 6).
public class BleStreamWindowTests
{
    private static async Task<bool> WaitFor(Func<bool> condition)
    {
        for (int i = 0; i < 200 && !condition(); i++) await Task.Delay(10);
        return condition();
    }

    private static async Task<byte[]> Read(Stream stream, int length)
    {
        byte[] buffer = new byte[length];
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        await stream.ReadExactlyAsync(buffer, timeout.Token);
        return buffer;
    }

    private static byte[] Data(int length) => Enumerable.Range(0, length).Select(i => (byte)(i * 7)).ToArray();

    [Fact]
    public async Task At_most_the_window_is_in_flight_and_sequence_numbers_go_in_order()
    {
        var (central, peripheral) = MemoryPacketLink.Pair();
        peripheral.MaxInFlight = 4;
        peripheral.Holding = true;
        using var down = new BleStream(peripheral);
        using var up = new BleStream(central);
        byte[] data = Data(19 * 10); // 10 packets at V = 20

        var write = down.WriteAsync(data).AsTask();
        Assert.True(await WaitFor(() => peripheral.Held.Count == 4));
        await Task.Delay(50);
        Assert.Equal(4, peripheral.Written.Count);
        for (int next = 0; next < 10; next++)
        {
            Assert.True(await WaitFor(() => peripheral.Held.Contains(next)));
            Assert.False(write.IsCompleted);
            peripheral.Take(next);
        }

        await write.WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(4, peripheral.MostInFlight);
        Assert.Equal(Enumerable.Range(0, 10), peripheral.Written.Select(packet => (int)packet[0]));
        Assert.Equal(data, await Read(up, data.Length));
    }

    [Fact]
    public async Task A_write_ends_only_once_every_packet_was_taken()
    {
        var (central, peripheral) = MemoryPacketLink.Pair();
        peripheral.MaxInFlight = 4;
        peripheral.Holding = true;
        using var down = new BleStream(peripheral);
        using var up = new BleStream(central);

        var write = down.WriteAsync(Data(19 * 3)).AsTask();
        Assert.True(await WaitFor(() => peripheral.Held.Count == 3));
        peripheral.Take(0);
        peripheral.Take(2);
        await Task.Delay(50);
        Assert.False(write.IsCompleted);
        peripheral.Take(1);
        await write.WaitAsync(TimeSpan.FromSeconds(5));
    }

    [Fact]
    public async Task Packets_taken_out_of_order_still_arrive_as_written()
    {
        var (central, peripheral) = MemoryPacketLink.Pair();
        peripheral.MaxInFlight = 4;
        peripheral.Holding = true;
        using var down = new BleStream(peripheral);
        using var up = new BleStream(central);
        byte[] data = Data(19 * 8);

        var write = down.WriteAsync(data).AsTask();
        int[][] rounds = [[3, 1, 0, 2], [7, 6, 5, 4]];
        foreach (int[] round in rounds)
        {
            Assert.True(await WaitFor(() => round.All(peripheral.Held.Contains)));
            foreach (int index in round) peripheral.Take(index);
        }

        await write.WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(data, await Read(up, data.Length));
        Assert.False(up.HasEnded);
    }

    [Fact]
    public async Task A_failed_packet_fails_the_write_and_ends_the_stream_after_the_rest()
    {
        var (central, peripheral) = MemoryPacketLink.Pair();
        peripheral.MaxInFlight = 4;
        peripheral.Holding = true;
        using var down = new BleStream(peripheral);
        using var up = new BleStream(central);
        var ended = new TaskCompletionSource<StreamClose>();
        down.Ended += close => ended.TrySetResult(close);

        var write = down.WriteAsync(Data(19 * 6)).AsTask();
        Assert.True(await WaitFor(() => peripheral.Held.Count == 4));
        peripheral.Fail(0);
        await Task.Delay(50);
        // Nothing new is started once one failed, and CLOSE waits for those in flight.
        Assert.Equal(4, peripheral.Written.Count);
        Assert.False(down.HasEnded);
        peripheral.Holding = false;
        peripheral.Take(1);
        peripheral.Take(3);
        await Task.Delay(50);
        Assert.False(down.HasEnded);
        peripheral.Take(2);

        await Assert.ThrowsAnyAsync<IOException>(() => write.WaitAsync(TimeSpan.FromSeconds(5)));
        Assert.Equal(new StreamClose(ByPeer: false, (byte)CloseReason.Normal), await ended.Task.WaitAsync(TimeSpan.FromSeconds(5)));
        Assert.True(await WaitFor(() => peripheral.Written.Count == 5));
        Assert.Equal("8000", Convert.ToHexString(peripheral.Written[4]));
        await Assert.ThrowsAnyAsync<IOException>(() => down.WriteAsync(new byte[] { 1 }).AsTask());
    }

    [Fact]
    public async Task A_window_of_one_awaits_each_packet_before_the_next()
    {
        var (central, peripheral) = MemoryPacketLink.Pair();
        peripheral.Holding = true;
        using var down = new BleStream(peripheral);
        using var up = new BleStream(central);
        byte[] data = Data(19 * 3);

        var write = down.WriteAsync(data).AsTask();
        for (int next = 0; next < 3; next++)
        {
            Assert.True(await WaitFor(() => peripheral.Held.Contains(next)));
            await Task.Delay(20);
            Assert.Equal(next + 1, peripheral.Written.Count);
            peripheral.Take(next);
        }

        await write.WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(1, peripheral.MostInFlight);
        Assert.Equal(data, await Read(up, data.Length));
    }

    [Theory]
    [InlineData(null, NotifyWindow.Default)]
    [InlineData("", NotifyWindow.Default)]
    [InlineData("1", 1)]
    [InlineData("8", 8)]
    [InlineData("0", NotifyWindow.Default)]
    [InlineData("9", NotifyWindow.Default)]
    [InlineData("x", NotifyWindow.Default)]
    public void The_notify_window_is_1_to_8(string? value, int window)
    {
        Assert.Equal(window, NotifyWindow.From(value));
    }
}
