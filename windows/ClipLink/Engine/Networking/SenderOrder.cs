namespace ClipboardDaemon.Networking;

// The receiver order rule (docs/ble-wire.md, section 10.5): a live entry from
// a peer goes on the clipboard only if its Timestamp is at least the newest
// one applied from that same peer in this run; otherwise it is history only.
// Timestamps are compared within one sender's clock only. Thread-safe.
public sealed class SenderOrder
{
    private readonly object gate = new();
    private readonly Dictionary<string, DateTime> newest = new();

    // Whether an entry from sender stamped at may be applied; if so it
    // becomes that sender's newest.
    public bool ShouldApply(string sender, DateTime at)
    {
        lock (gate)
        {
            if (newest.TryGetValue(sender, out var last) && at < last) return false;
            newest[sender] = at;
            return true;
        }
    }
}
