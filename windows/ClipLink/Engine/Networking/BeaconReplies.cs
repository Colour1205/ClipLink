// Who gets a beacon sent straight back, and when.
//
// Broadcast reaches some devices one way only: a Wi-Fi access point or a
// phone in power save can drop the broadcasts one side sends while the other
// side's get through. So a device that hears a beacon answers its sender with
// its own beacon by unicast, which those filters leave alone; then hearing in
// one direction is enough for both to see each other. At most once per sender
// per ReplyGapMs, so two devices answering each other cost one datagram each
// way per gap. Same rule as the HarmonyOS app's BeaconReplies.ets.

using System.Net;

namespace ClipboardDaemon.Networking;

public class BeaconReplies
{
    public const long ReplyGapMs = 10_000;
    // Senders remembered before the list starts over.
    private const int MaxSenders = 64;

    private readonly Dictionary<IPAddress, long> lastReply = new();
    private readonly object gate = new();

    // Whether to answer the beacon from sender now; true also counts as
    // answering it.
    public bool ShouldReply(IPAddress sender, long nowMs)
    {
        lock (gate)
        {
            if (lastReply.TryGetValue(sender, out long last))
            {
                if (nowMs - last < ReplyGapMs) return false;
            }
            else if (lastReply.Count >= MaxSenders)
            {
                lastReply.Clear();
            }
            lastReply[sender] = nowMs;
            return true;
        }
    }
}
