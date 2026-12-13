namespace ClipboardDaemon.Ble;

// How long a peer is left alone after BLE attempts fail (design section 1).
// Only Ident failures after the peer's key signed P1 count (a token alone
// may be a stranger's replay), handshake failures, and a connect error that
// failed again on its one immediate retry. Every Threshold counted failures the peer
// waits: First the first time, Then after that, until a link succeeds.
// Thread-safe.
public sealed class BleBackoff
{
    public const int Threshold = 3;
    public static readonly TimeSpan First = TimeSpan.FromSeconds(60);
    public static readonly TimeSpan Then = TimeSpan.FromMinutes(5);

    private readonly object gate = new();
    private readonly Dictionary<string, State> peers = new();

    private sealed class State
    {
        public int Failures;
        public int Waits;
        public DateTime Until;
    }

    public void Failed(string peer, DateTime now)
    {
        lock (gate)
        {
            if (!peers.TryGetValue(peer, out var state)) peers[peer] = state = new State();
            if (++state.Failures < Threshold) return;
            state.Until = now + (state.Waits == 0 ? First : Then);
            state.Waits++;
            state.Failures = 0;
        }
    }

    public void Succeeded(string peer)
    {
        lock (gate) peers.Remove(peer);
    }

    public bool IsWaiting(string peer, DateTime now)
    {
        lock (gate) return peers.TryGetValue(peer, out var state) && now < state.Until;
    }
}
