namespace ClipboardDaemon.Networking;

// What a new link does to the peer's current one (design section 1, "Back to
// IP", and docs/ble-wire.md section 10.4). The newest link no longer simply
// wins:
// - BLE never replaces an IP link: it is parked beside it as the standby
//   (Standby) when the BLE link's handshakes both named "ble-standby", and
//   refused (Refuse) otherwise.
// - A link that proved its session is kept until the new one proves itself
//   too: Defer (the existing replay guard). When the new one is IP and the old
//   one BLE, the BLE link then drains, or is parked, rather than closing
//   (Drains).
// - Otherwise the new one takes over at once: Take.
public enum Precedence { Take, Defer, Refuse, Standby }

public static class LinkPrecedence
{
    // standbyCap: the incoming link's handshakes both named "ble-standby".
    public static Precedence Decide(LinkTransport incoming, LinkTransport? existing, bool existingProven, bool standbyCap = false)
    {
        if (existing == null) return Precedence.Take;
        if (incoming == LinkTransport.Ble && existing == LinkTransport.Tcp) return standbyCap ? Precedence.Standby : Precedence.Refuse;
        return existingProven ? Precedence.Defer : Precedence.Take;
    }

    // Whether the replaced link goes to the standby slot instead of closing.
    public static bool Drains(LinkTransport incoming, LinkTransport replaced) =>
        incoming == LinkTransport.Tcp && replaced == LinkTransport.Ble;
}

// When a BLE link an IP link replaced closes (design section 1): once its line
// in flight is done and the IP link has been up Settle, or at HardClose
// whatever it is doing. A parked standby (a "ble-standby" peer) has no timer.
public static class DrainRule
{
    public static readonly TimeSpan Settle = TimeSpan.FromSeconds(30);
    public static readonly TimeSpan HardClose = TimeSpan.FromSeconds(60);

    public static bool ShouldClose(bool lineInFlight, TimeSpan ipUpFor, bool standby = false) =>
        !standby && (ipUpFor >= HardClose || (!lineInFlight && ipUpFor >= Settle));
}
