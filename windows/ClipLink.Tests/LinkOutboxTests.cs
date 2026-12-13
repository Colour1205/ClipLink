using ClipboardDaemon.Networking;
using Xunit;

namespace ClipLink.Tests;

// A BLE link's two-lane outbox: one line in flight, the live lane first.
public class LinkOutboxTests
{
    // A writer whose writes finish only when the test lets them.
    private sealed class GatedWriter
    {
        public readonly List<string> Written = new();
        private readonly SemaphoreSlim allowed = new(0);
        private readonly SemaphoreSlim started = new(0);

        public async Task Write(ReadOnlyMemory<byte> line)
        {
            started.Release();
            await allowed.WaitAsync();
            lock (Written) Written.Add(System.Text.Encoding.ASCII.GetString(line.Span));
        }

        public Task Started() => started.WaitAsync(TimeSpan.FromSeconds(5));
        public void Allow(int count = 1) => allowed.Release(count);
    }

    private static ReadOnlyMemory<byte> Line(string text) => System.Text.Encoding.ASCII.GetBytes(text);

    [Fact]
    public async Task Live_lines_overtake_queued_history_but_not_the_line_in_flight()
    {
        var writer = new GatedWriter();
        var outbox = new LinkOutbox(writer.Write);
        var first = outbox.Enqueue(Line("h1"), OutboxLane.History);
        await writer.Started();
        Assert.True(outbox.Busy);
        var h2 = outbox.Enqueue(Line("h2"), OutboxLane.History);
        var live = outbox.Enqueue(Line("live"), OutboxLane.Live);
        writer.Allow(3);
        await Task.WhenAll(first, h2, live).WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(new[] { "h1", "live", "h2" }, writer.Written);
    }

    [Fact]
    public async Task Each_lane_keeps_its_order()
    {
        var writer = new GatedWriter();
        var outbox = new LinkOutbox(writer.Write);
        var tasks = new[] { "l1", "l2", "l3" }.Select(text => outbox.Enqueue(Line(text), OutboxLane.Live)).ToList();
        writer.Allow(3);
        await Task.WhenAll(tasks).WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(new[] { "l1", "l2", "l3" }, writer.Written);
        Assert.False(outbox.Busy);
    }

    [Fact]
    public async Task Closing_fails_what_still_waits()
    {
        var writer = new GatedWriter();
        var outbox = new LinkOutbox(writer.Write);
        var inFlight = outbox.Enqueue(Line("a"), OutboxLane.Live);
        await writer.Started();
        var waiting = outbox.Enqueue(Line("b"), OutboxLane.History);
        outbox.Close();
        await Assert.ThrowsAsync<ObjectDisposedException>(() => waiting);
        await Assert.ThrowsAsync<ObjectDisposedException>(() => outbox.Enqueue(Line("c"), OutboxLane.Live));
        writer.Allow();
        await inFlight.WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(new[] { "a" }, writer.Written);
    }

    [Fact]
    public async Task A_failed_write_fails_only_its_line()
    {
        int calls = 0;
        var outbox = new LinkOutbox(_ => ++calls == 1 ? Task.FromException(new IOException("gone")) : Task.CompletedTask);
        await Assert.ThrowsAsync<IOException>(() => outbox.Enqueue(Line("a"), OutboxLane.Live));
        await outbox.Enqueue(Line("b"), OutboxLane.Live).WaitAsync(TimeSpan.FromSeconds(5));
    }

    [Fact]
    public async Task Big_lines_feed_the_rate()
    {
        var rate = new LinkRate();
        var outbox = new LinkOutbox(async _ => await Task.Delay(20), rate);
        await outbox.Enqueue(new byte[LinkRate.MinSampleBytes], OutboxLane.History).WaitAsync(TimeSpan.FromSeconds(5));
        Assert.NotNull(rate.BytesPerSecond);
    }
}
