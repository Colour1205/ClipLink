namespace ClipboardDaemon.Networking;

// What a new link does to the peer's current one (design section 1, "Back to
// IP"). The newest link no longer simply wins:
// - BLE never replaces an IP link: Refuse.
// - A link that proved its session is kept until the new one proves itself
//   too: Defer (the existing replay guard). When the new one is IP and the old
//   one BLE, the BLE link then drains rather than closing (Drains).
// - Otherwise the new one takes over at once: Take.
public enum Precedence { Take, Defer, Refuse }

public static class LinkPrecedence
{
    public static Precedence Decide(LinkTransport incoming, LinkTransport? existing, bool existingProven)
    {
        if (existing == null) return Precedence.Take;
        if (incoming == LinkTransport.Ble && existing == LinkTransport.Tcp) return Precedence.Refuse;
        return existingProven ? Precedence.Defer : Precedence.Take;
    }

    // Whether the replaced link goes to the draining slot instead of closing.
    public static bool Drains(LinkTransport incoming, LinkTransport replaced) =>
        incoming == LinkTransport.Tcp && replaced == LinkTransport.Ble;
}

// When a BLE link an IP link replaced closes (design section 1): once its line
// in flight is done and the IP link has been up Settle, or at HardClose
// whatever it is doing.
public static class DrainRule
{
    public static readonly TimeSpan Settle = TimeSpan.FromSeconds(30);
    public static readonly TimeSpan HardClose = TimeSpan.FromSeconds(60);

    public static bool ShouldClose(bool lineInFlight, TimeSpan ipUpFor) =>
        ipUpFor >= HardClose || (!lineInFlight && ipUpFor >= Settle);
}
