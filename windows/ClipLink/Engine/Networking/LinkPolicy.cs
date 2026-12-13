using ClipboardDaemon.Storage;

namespace ClipboardDaemon.Networking;

public enum LinkTransport { Tcp, Ble }

// What may travel over one link (design section 5). TCP takes everything. A
// BLE link takes text always, a picture only up to its rate's cap, and never
// a file: not the entry, not its bytes, not a request for them. Files and
// bigger pictures come through history sync once an IP link is back. Checked
// for live entries, heads, history answers and file streams alike, since a
// peer may ask for keys it learned elsewhere.
public sealed class LinkPolicy
{
    public static readonly LinkPolicy Tcp = new(LinkTransport.Tcp, null);

    private LinkPolicy(LinkTransport transport, LinkRate? rate)
    {
        Transport = transport;
        Rate = rate;
    }

    public static LinkPolicy Ble(LinkRate rate) => new(LinkTransport.Ble, rate);

    public LinkTransport Transport { get; }
    public LinkRate? Rate { get; }

    public bool CarriesFiles => Transport == LinkTransport.Tcp;

    public bool Takes(ClipboardEntry entry)
    {
        if (Rate is null) return true;
        return entry.Type switch
        {
            "text" => true,
            "image" => RawImageBytes(entry.Content) <= Rate.ImageCapBytes,
            _ => false,
        };
    }

    // What a head over this link lists, from history it may be sent: on BLE
    // the text, and only the newest picture, so a reconnect over BLE can't
    // queue a backlog of pictures. Newest first, as the head lists them.
    public IEnumerable<ClipboardEntry> ForHead(IEnumerable<ClipboardEntry> history)
    {
        var newestFirst = history.OrderByDescending(entry => HistoryHead.UnixMs(entry.Timestamp));
        if (Rate is null) return newestFirst;
        bool imageListed = false;
        return newestFirst.Where(entry =>
        {
            if (!Takes(entry)) return false;
            if (entry.Type != "image") return true;
            if (imageListed) return false;
            imageListed = true;
            return true;
        }).ToList();
    }

    // A picture's size before Base64, from its Content's length.
    public static long RawImageBytes(string? base64)
    {
        if (string.IsNullOrEmpty(base64)) return 0;
        long length = base64.Length / 4 * 3;
        if (base64.EndsWith("==")) length -= 2;
        else if (base64.EndsWith('=')) length -= 1;
        return Math.Max(0, length);
    }
}
