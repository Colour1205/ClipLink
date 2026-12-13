namespace ClipboardDaemon.Ble;

// When a trusted peer without an IP link becomes a BLE candidate (design
// section 1): once it has had no connection for Wait, counted from engine
// start or its last disconnect. An IP dial that fails starts the count if it
// isn't running. Hysteresis: when an IP link goes within Hysteresis of a BLE
// link to the same peer closing, BLE may come back at once. Thread-safe.
public sealed class BleFallbackClock
{
    public static readonly TimeSpan Wait = TimeSpan.FromSeconds(20);
    public static readonly TimeSpan Hysteresis = TimeSpan.FromSeconds(60);

    private readonly object gate = new();
    private readonly DateTime started;
    private readonly TimeSpan wait;
    private readonly HashSet<string> connected = new();
    private readonly Dictionary<string, DateTime> absentSince = new();
    private readonly Dictionary<string, DateTime> bleClosedAt = new();

    // wait: Wait, except in tests.
    public BleFallbackClock(DateTime started, TimeSpan? wait = null)
    {
        this.started = started;
        this.wait = wait ?? Wait;
    }

    public void Connected(string peer)
    {
        lock (gate)
        {
            connected.Add(peer);
            absentSince.Remove(peer);
        }
    }

    // The peer has no link left.
    public void Disconnected(string peer, DateTime now)
    {
        lock (gate)
        {
            connected.Remove(peer);
            bool bleJustClosed = bleClosedAt.TryGetValue(peer, out var closedAt) && now - closedAt <= Hysteresis;
            absentSince[peer] = bleJustClosed ? now - wait : now;
        }
    }

    // A BLE link to the peer closed (its IP link may still be up).
    public void BleClosed(string peer, DateTime now)
    {
        lock (gate) bleClosedAt[peer] = now;
    }

    public void IpFailed(string peer, DateTime now)
    {
        lock (gate)
        {
            if (!connected.Contains(peer) && !absentSince.ContainsKey(peer)) absentSince[peer] = now;
        }
    }

    public bool IsDue(string peer, DateTime now)
    {
        lock (gate)
        {
            if (connected.Contains(peer)) return false;
            DateTime since = absentSince.TryGetValue(peer, out var at) ? at : started;
            return now - since >= wait;
        }
    }
}
