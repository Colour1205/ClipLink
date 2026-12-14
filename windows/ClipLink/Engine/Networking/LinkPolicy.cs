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

    // How much a history_head over this link lists at most (docs/ble-wire.md,
    // section 8): on BLE the newest BleHeadKeys keys and BleHeadDeleted
    // tombstones, so a fresh link's first message is a few KB, not the 85 KB
    // of a full head. Receivers read both lists as "at most"; the next IP
    // link's head carries the rest.
    public const int BleHeadKeys = 20;
    public const int BleHeadDeleted = 50;

    public int HeadKeys => Transport == LinkTransport.Ble ? BleHeadKeys : HistoryHead.MaxKeys;

    public int HeadDeleted => Transport == LinkTransport.Ble ? BleHeadDeleted : HistoryHead.MaxDeleted;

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

    // What one history_request answer over this link holds, from the
    // requested entries it takes, newest first. On BLE: text up to
    // AnswerTextBytes (the newest text always, whatever its size, as a live
    // one would go), and only the newest picture, so one answer can't hold
    // the link for minutes. The rest is left out, as keys this device lacks
    // are; the asker gets it from the head of its next IP link.
    public const int AnswerTextBytes = 4 * 1024;

    public IEnumerable<ClipboardEntry> ForAnswer(IEnumerable<ClipboardEntry> entries)
    {
        var newestFirst = entries.Where(Takes).OrderByDescending(entry => HistoryHead.UnixMs(entry.Timestamp));
        if (Rate is null) return newestFirst.ToList();
        var answer = new List<ClipboardEntry>();
        bool imageTaken = false;
        long textBytes = 0;
        foreach (var entry in newestFirst)
        {
            if (entry.Type == "image")
            {
                if (imageTaken) continue;
                imageTaken = true;
                answer.Add(entry);
                continue;
            }
            long size = System.Text.Encoding.UTF8.GetByteCount(entry.Content ?? "");
            if (textBytes > 0 && textBytes + size > AnswerTextBytes) continue;
            textBytes += Math.Max(size, 1);
            answer.Add(entry);
        }
        return answer;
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
