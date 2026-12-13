namespace ClipboardDaemon.Ble;

// Joins scan responses to their adverts (design section 3): Windows reports a
// scan response as an event of its own, matched to the advert by address and
// address type. An advert is passed on with the token of a response seen
// within Fresh of it. One that has had no response for TokenWait is passed on
// tokenless (an iOS peripheral, or a response that never arrived). Not
// thread-safe: the scanner calls it from one event thread at a time.
public sealed class AdvertJoin
{
    public static readonly TimeSpan Fresh = TimeSpan.FromSeconds(10);
    public static readonly TimeSpan TokenWait = TimeSpan.FromSeconds(2);

    private readonly Dictionary<(ulong, BleAddressType), Seen> seen = new();

    private sealed class Seen
    {
        public DateTime? FirstPrimary;
        public DateTime? LastPrimary;
        public byte[]? Token;
        public DateTime TokenAt;
    }

    // A primary advert (it carried the ClipLink service UUID): the advert to
    // act on, or null while its scan response may still come.
    public BleAdvert? Primary(ulong address, BleAddressType type, DateTime now)
    {
        var entry = Entry(address, type, now);
        if (entry.FirstPrimary == null || now - entry.LastPrimary > Fresh) entry.FirstPrimary = now;
        entry.LastPrimary = now;
        if (entry.Token != null && now - entry.TokenAt <= Fresh) return new BleAdvert(address, type, entry.Token, now);
        return now - entry.FirstPrimary >= TokenWait ? new BleAdvert(address, type, null, now) : null;
    }

    // A scan response; token is null unless it held a ClipLink token.
    public BleAdvert? Response(ulong address, BleAddressType type, byte[]? token, DateTime now)
    {
        if (token == null) return null;
        var entry = Entry(address, type, now);
        entry.Token = token;
        entry.TokenAt = now;
        return entry.LastPrimary is { } last && now - last <= Fresh ? new BleAdvert(address, type, token, now) : null;
    }

    private Seen Entry(ulong address, BleAddressType type, DateTime now)
    {
        if (seen.Count > 256)
        {
            foreach (var key in seen.Where(pair => now - (pair.Value.LastPrimary ?? pair.Value.TokenAt) > Fresh).Select(pair => pair.Key).ToList())
            {
                seen.Remove(key);
            }
        }
        if (!seen.TryGetValue((address, type), out var entry)) seen[(address, type)] = entry = new Seen();
        return entry;
    }
}
