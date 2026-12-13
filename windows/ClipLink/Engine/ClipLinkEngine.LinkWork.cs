using System.Collections.Concurrent;
using ClipboardDaemon.Networking;

namespace ClipboardDaemon.Engine;

// What a link still owes or is owed - files in either direction, history
// requests, a head waiting for its batch - ends when the link closes, or
// when it is parked as a standby (docs/ble-wire.md, section 10.4), which
// carries none of it. What it was asked for and never sent is asked again of
// the links that are left.
public sealed partial class ClipLinkEngine
{
    // Cancelled when a link's outgoing file streams are cut (it was parked).
    private readonly ConcurrentDictionary<PeerConnection, CancellationTokenSource> streamCuts = new();
    private readonly TransportDebounce transportIcon = new();

    private void ReleaseLinkWork(PeerConnection conn)
    {
        parkedHeads.TryRemove(conn, out _);
        CutStreamsTo(conn);
        // What it was still sending is cut short, and is asked for
        // elsewhere - from the live link that replaced it, say.
        AbandonTransfersFrom(conn);
        // A stack its history_head started, whose batch never came, is not
        // waiting for more - nor one its answers were making.
        bool stacksChanged = historyAccess.EndHead(conn);
        var dropped = syncRequests.Close(conn);
        stacksChanged |= historyAccess.EndSync(conn);
        if (stacksChanged) NotifyHistoryChanged();
        if (dropped.Count > 0)
        {
            AskAgain(conn, convenience: dropped.Any(request => request.Convenience));
        }
    }

    // Cancelled when the streams to conn are cut; a closed link's never is
    // (conn.Closed ends those).
    private CancellationToken StreamsCutOn(PeerConnection conn) =>
        conn.Closed.IsCancellationRequested ? CancellationToken.None : streamCuts.GetOrAdd(conn, _ => new()).Token;

    private void CutStreamsTo(PeerConnection conn)
    {
        if (streamCuts.TryRemove(conn, out var cut)) cut.Cancel();
    }

    // ip took a BLE link's place in the map: the device row shows IP only once
    // it has held it for TransportDebounce.Delay (plan section 3.7).
    private void ShowIpAfterDebounce(PeerConnection ip)
    {
        transportIcon.IpTookOver(ip, DateTime.UtcNow);
        _ = Task.Delay(TransportDebounce.Delay, stopping.Token).ContinueWith(
            t => NotifyDevicesChanged(), CancellationToken.None, TaskContinuationOptions.OnlyOnRanToCompletion, TaskScheduler.Default);
    }
}
