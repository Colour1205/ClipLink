using ClipboardDaemon.Storage;

namespace ClipboardDaemon.Networking;

public enum LinkTransport { Tcp, Ble }

// What may travel over one link (design section 5). TCP takes everything. A
// BLE link takes text only: no picture and no file, not the entry, not its
// bytes, not a request for them. Pictures and files come through history sync
// once an IP link is back. Checked for live entries, heads, history answers
// and file streams alike, since a peer may ask for keys it learned elsewhere.
public sealed class LinkPolicy
{
    public static readonly LinkPolicy Tcp = new(LinkTransport.Tcp);
    public static readonly LinkPolicy Ble = new(LinkTransport.Ble);

    private LinkPolicy(LinkTransport transport) => Transport = transport;

    public LinkTransport Transport { get; }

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

    public bool Takes(ClipboardEntry entry) => Transport == LinkTransport.Tcp || entry.Type == "text";

    // What a head over this link lists, from history it may be sent: newest
    // first, as the head lists them; on BLE only the text.
    public IEnumerable<ClipboardEntry> ForHead(IEnumerable<ClipboardEntry> history) =>
        history.Where(Takes).OrderByDescending(entry => HistoryHead.UnixMs(entry.Timestamp)).ToList();

    // What one history_request answer over this link holds, from the
    // requested entries it takes, newest first. On BLE: text up to
    // AnswerTextBytes (the newest text always, whatever its size, as a live
    // one would go), so one answer can't hold the link for minutes. The rest
    // is left out, as keys this device lacks are; the asker gets it from the
    // head of its next IP link.
    public const int AnswerTextBytes = 4 * 1024;

    public IEnumerable<ClipboardEntry> ForAnswer(IEnumerable<ClipboardEntry> entries)
    {
        var newestFirst = ForHead(entries);
        if (Transport == LinkTransport.Tcp) return newestFirst;
        var answer = new List<ClipboardEntry>();
        long textBytes = 0;
        foreach (var entry in newestFirst)
        {
            long size = System.Text.Encoding.UTF8.GetByteCount(entry.Content ?? "");
            if (textBytes > 0 && textBytes + size > AnswerTextBytes) continue;
            textBytes += Math.Max(size, 1);
            answer.Add(entry);
        }
        return answer;
    }
}
