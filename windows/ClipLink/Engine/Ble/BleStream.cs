using System.Diagnostics;

namespace ClipboardDaemon.Ble;

// A byte stream over one GATT connection's packets (docs/ble-wire.md,
// section 6). Writes are cut into DATA packets of PayloadMax(V) bytes, V read
// again before each one, with at most the link's MaxInFlight of them not yet
// taken (see WriteAsync). Received
// packets go through a ReorderBuffer; its close (gap, window, overflow, bad
// packet) sends CLOSE and drops the link, a peer's CLOSE or a dropped link
// ends the stream. Bytes delivered before the end stay readable, then reads
// return 0.
//
// Ident and the ClipLink lines run over it alike, sequence numbers starting at
// 0 with the first Ident byte in each direction.
public sealed class BleStream : Stream
{
    private static readonly TimeSpan GapCheck = TimeSpan.FromMilliseconds(250);
    private static readonly TimeSpan CloseWriteWait = TimeSpan.FromMilliseconds(500);

    private readonly IBlePacketLink link;
    private readonly ReorderBuffer reorder;
    private readonly BleReadQueue incoming = new();
    private readonly object receiveGate = new();
    private readonly SemaphoreSlim writeGate = new(1, 1);
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly Timer gapTimer;
    private int sendSeq;
    private int ended;

    public BleStream(IBlePacketLink link)
    {
        this.link = link;
        reorder = new ReorderBuffer(incoming.Add, unreadBytes: () => incoming.Unread);
        gapTimer = new Timer(_ => CheckGap(), null, GapCheck, GapCheck);
        link.PacketReceived += OnPacket;
        link.Dropped += OnDropped;
    }

    // How the stream ended, once it has.
    public StreamClose? EndedWith { get; private set; }

    public bool HasEnded => Volatile.Read(ref ended) == 1;

    // Raised once, when the stream ends for any reason.
    public event Action<StreamClose>? Ended;

    // Ends the stream from this side: sends CLOSE with reason (best effort)
    // and drops the link.
    public void Close(CloseReason reason) => Finish(new StreamClose(ByPeer: false, (byte)reason));

    public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default) =>
        await incoming.ReadAsync(buffer, cancellationToken);

    public override Task<int> ReadAsync(byte[] buffer, int offset, int count, CancellationToken cancellationToken) =>
        ReadAsync(buffer.AsMemory(offset, count), cancellationToken).AsTask();

    public override int Read(byte[] buffer, int offset, int count) =>
        ReadAsync(buffer.AsMemory(offset, count)).AsTask().GetAwaiter().GetResult();

    // Up to link.MaxInFlight packets are started before the oldest is awaited
    // (the platform may finish them in any order; the peer's reorder window
    // takes that). They are started one at a time, in sequence order, and
    // never cancelled: a cancelled one would leave a hole. cancellationToken
    // is looked at only before each new packet. The write ends once every
    // packet of it was taken, so a line's task faults if any of its packets
    // failed and CLOSE never goes ahead of data. A write that fails or stops
    // after its first packet left a cut line or a hole: the stream ends.
    public override async ValueTask WriteAsync(ReadOnlyMemory<byte> buffer, CancellationToken cancellationToken = default)
    {
        await writeGate.WaitAsync(cancellationToken);
        var pending = new Queue<Task>();
        bool started = false;
        bool failed = false;
        try
        {
            int window = Math.Max(1, link.MaxInFlight);
            int at = 0;
            while (at < buffer.Length)
            {
                if (HasEnded) throw new IOException("The BLE link closed.");
                cancellationToken.ThrowIfCancellationRequested();
                if (pending.Count >= window)
                {
                    await pending.Dequeue();
                    continue; // the link may have ended or V changed meanwhile
                }
                int size = Math.Min(SegmentCodec.PayloadMax(link.ValueMax), buffer.Length - at);
                byte[] packet = SegmentCodec.Data(sendSeq, buffer.Span.Slice(at, size));
                sendSeq = (sendSeq + 1) % SegmentCodec.SeqModulus;
                started = true;
                pending.Enqueue(link.WriteAsync(packet, CancellationToken.None));
                at += size;
            }
            while (pending.Count > 0) await pending.Dequeue();
        }
        catch
        {
            failed = started;
            throw;
        }
        finally
        {
            if (failed)
            {
                // The rest still in flight finish (or fail) before CLOSE.
                try { await Task.WhenAll(pending); } catch (Exception) { }
                Close(CloseReason.Normal);
            }
            writeGate.Release();
        }
    }

    public override Task WriteAsync(byte[] buffer, int offset, int count, CancellationToken cancellationToken) =>
        WriteAsync(buffer.AsMemory(offset, count), cancellationToken).AsTask();

    public override void Write(byte[] buffer, int offset, int count) =>
        WriteAsync(buffer.AsMemory(offset, count)).AsTask().GetAwaiter().GetResult();

    public override void Flush() { }

    public override Task FlushAsync(CancellationToken cancellationToken) => Task.CompletedTask;

    public override bool CanRead => true;
    public override bool CanWrite => true;
    public override bool CanSeek => false;
    public override long Length => throw new NotSupportedException();
    public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
    public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
    public override void SetLength(long value) => throw new NotSupportedException();

    protected override void Dispose(bool disposing)
    {
        if (disposing) Close(CloseReason.Normal);
        base.Dispose(disposing);
    }

    private void OnPacket(byte[] packet)
    {
        StreamClose? closed;
        lock (receiveGate)
        {
            reorder.Push(packet, clock.ElapsedMilliseconds);
            closed = reorder.Closed;
        }
        if (closed is { } close) Finish(close);
    }

    private void CheckGap()
    {
        StreamClose? closed;
        lock (receiveGate)
        {
            reorder.Tick(clock.ElapsedMilliseconds);
            closed = reorder.Closed;
        }
        if (closed is { } close) Finish(close);
    }

    // Gone without a CLOSE: the same as a peer's normal one.
    private void OnDropped() => Finish(new StreamClose(ByPeer: true, (byte)CloseReason.Normal));

    private void Finish(StreamClose close)
    {
        if (Interlocked.Exchange(ref ended, 1) == 1) return;
        EndedWith = close;
        BleTrace.Line($"stream ended: {(close.ByPeer ? "peer" : "self")} {(CloseReason)close.Reason}");
        gapTimer.Dispose();
        link.PacketReceived -= OnPacket;
        link.Dropped -= OnDropped;
        incoming.Complete();
        if (close.ByPeer) link.Dispose();
        else _ = SendCloseAndDrop((CloseReason)close.Reason);
        Ended?.Invoke(close);
    }

    // CLOSE is best effort: not behind a long write, and never for long.
    private async Task SendCloseAndDrop(CloseReason reason)
    {
        try
        {
            if (await writeGate.WaitAsync(CloseWriteWait))
            {
                try
                {
                    using var timeout = new CancellationTokenSource(CloseWriteWait);
                    await link.WriteAsync(SegmentCodec.Close(reason), timeout.Token);
                }
                finally
                {
                    writeGate.Release();
                }
            }
        }
        catch (Exception)
        {
            // the link is going anyway
        }
        finally
        {
            link.Dispose();
        }
    }
}
