namespace ClipboardDaemon.Ble;

// Puts a peripheral's Rx writes back in the order they arrived when their
// handlers finish out of order (docs/ble-wire.md, section 7: "fed in in
// arrival order"). Take numbers a write as its event comes, before any
// await; Done hands in its packet (null for one whose request failed), and
// every write numbered before it that is done goes out in turn. One that
// never finishes holds the rest back for at most MaxWaiting writes: then it
// is skipped, and the segment sequence finds the hole. Thread-safe.
public sealed class ArrivalOrder
{
    public const int MaxWaiting = 32;

    private readonly object gate = new();
    private readonly SortedDictionary<long, byte[]?> done = new();
    private readonly Action<byte[]> deliver;
    private long taken;
    private long due;

    public ArrivalOrder(Action<byte[]> deliver) => this.deliver = deliver;

    public long Take()
    {
        lock (gate) return taken++;
    }

    public void Done(long ticket, byte[]? packet)
    {
        lock (gate)
        {
            if (ticket < due) return;
            done[ticket] = packet;
            if (done.Count > MaxWaiting) due = done.Keys.First();
            while (done.Remove(due, out var ready))
            {
                due++;
                if (ready != null) deliver(ready);
            }
        }
    }
}
