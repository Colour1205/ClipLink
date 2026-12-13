namespace ClipboardDaemon.Ble;

// How a BLE stream ended: Reason is the CLOSE byte, ByPeer whether the peer
// sent it (otherwise this side closes, and sends it).
public readonly record struct StreamClose(bool ByPeer, byte Reason);

// The receiving side of the segment layer (docs/ble-wire.md, section 6): puts
// DATA packets back in order and hands their payloads to deliver. With
// d = (seq - next) mod 64: d = 0 is delivered, followed by whatever was
// parked behind it; 1..8 not yet parked is parked; anything else closes the
// stream (Window). A gap that stays open over 2000 ms closes it (Gap), as do
// a zero-length packet or a DATA one with no payload (BadPacket) and more
// than 4 MiB unread (Overflow). A CLOSE from the peer ends it. After a close every packet is ignored.
//
// Not thread-safe: one receive loop calls it. Times are any millisecond clock.
// Payloads are slices of the pushed packets, which must not be reused.
public sealed class ReorderBuffer
{
    public const int Window = 8;
    public const long GapMs = 2000;
    public const long MaxUnreadBytes = 4L * 1024 * 1024;

    private readonly Action<ReadOnlyMemory<byte>> deliver;
    private readonly Func<long> unreadBytes;
    private readonly Dictionary<int, ReadOnlyMemory<byte>> parked = new();
    private long parkedBytes;
    private long? gapSince;

    // unreadBytes: what was delivered and not read yet (for the 4 MiB rule);
    // none when not given.
    public ReorderBuffer(Action<ReadOnlyMemory<byte>> deliver, int next = 0, Func<long>? unreadBytes = null)
    {
        this.deliver = deliver;
        this.unreadBytes = unreadBytes ?? (() => 0);
        Next = next;
    }

    public int Next { get; private set; }
    public StreamClose? Closed { get; private set; }

    public void Push(ReadOnlyMemory<byte> packet, long nowMs)
    {
        Tick(nowMs);
        if (Closed != null) return;
        var segment = SegmentCodec.Decode(packet);
        switch (segment.Kind)
        {
            case SegmentKind.Invalid:
                CloseSelf(CloseReason.BadPacket);
                return;
            case SegmentKind.Ignore:
                return;
            case SegmentKind.Close:
                Closed = new StreamClose(ByPeer: true, segment.Reason);
                Drop();
                return;
        }
        if (segment.Payload.IsEmpty)
        {
            CloseSelf(CloseReason.BadPacket); // a DATA header with no payload
            return;
        }
        int distance = (segment.Seq - Next + SegmentCodec.SeqModulus) % SegmentCodec.SeqModulus;
        if (distance == 0)
        {
            DeliverInOrder(segment.Payload, nowMs);
        }
        else if (distance <= Window && !parked.ContainsKey(segment.Seq))
        {
            parked[segment.Seq] = segment.Payload;
            parkedBytes += segment.Payload.Length;
            gapSince ??= nowMs;
        }
        else
        {
            CloseSelf(CloseReason.Window);
            return;
        }
        if (unreadBytes() + parkedBytes > MaxUnreadBytes) CloseSelf(CloseReason.Overflow);
    }

    // Closes the stream (Gap) if a gap has been open over GapMs at nowMs.
    public void Tick(long nowMs)
    {
        if (Closed == null && gapSince is { } since && nowMs - since > GapMs) CloseSelf(CloseReason.Gap);
    }

    private void DeliverInOrder(ReadOnlyMemory<byte> payload, long nowMs)
    {
        deliver(payload);
        Advance();
        while (parked.Remove(Next, out var next))
        {
            parkedBytes -= next.Length;
            deliver(next);
            Advance();
        }
        gapSince = parked.Count == 0 ? null : nowMs;
    }

    private void Advance() => Next = (Next + 1) % SegmentCodec.SeqModulus;

    private void CloseSelf(CloseReason reason)
    {
        Closed = new StreamClose(ByPeer: false, (byte)reason);
        Drop();
    }

    private void Drop()
    {
        parked.Clear();
        parkedBytes = 0;
        gapSince = null;
    }
}
