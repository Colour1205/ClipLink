using System.Collections.Concurrent;
using ClipboardDaemon.Networking;

namespace ClipboardDaemon.Engine;

// The BLE links an IP link replaced (design section 1, "Back to IP"). Such a
// link leaves the connection map, so nothing new is sent on it, and waits in
// drainingBle until DrainRule closes it: its line in flight done and the IP
// link up 30 s, or 60 s at most. If the IP link dies first, the BLE link goes
// back in the map with no reconnect.
public sealed partial class ClipLinkEngine
{
    private sealed record DrainingLink(PeerConnection Ble, PeerConnection Ip, DateTime Since);

    private readonly ConcurrentDictionary<string, DrainingLink> drainingBle = new();

    private static bool OverBle(PeerConnection conn) => conn.Link.Transport == LinkTransport.Ble;

    // Whether the peer has a link that isn't BLE. One on BLE only is still
    // dialled over IP, which then takes its place.
    private bool HasIpLink(string peer) => connectionsByDeviceId.TryGetValue(peer, out var conn) && !OverBle(conn);

    // previous was replaced by conn: drained if it is BLE and conn IP, else closed.
    private void Retire(PeerConnection previous, PeerConnection conn)
    {
        if (!LinkPrecedence.Drains(conn.Link.Transport, previous.Link.Transport))
        {
            previous.Close();
            return;
        }
        var draining = new DrainingLink(previous, conn, DateTime.UtcNow);
        drainingBle.AddOrUpdate(conn.PeerDeviceId, draining, (_, older) =>
        {
            if (older.Ble != previous) older.Ble.Close();
            return draining;
        });
        Console.WriteLine($"[ble] {DeviceLabel.ShortId(conn.PeerDeviceId)} is back on IP - the BLE link drains");
    }

    // Closes the drained links whose time has come. Run by the BLE loop.
    private void DrainTick(DateTime now)
    {
        foreach (var (peer, draining) in drainingBle)
        {
            if (!DrainRule.ShouldClose(draining.Ble.OutboxBusy, now - draining.Since)) continue;
            if (!drainingBle.TryRemove(new KeyValuePair<string, DrainingLink>(peer, draining))) continue;
            bleClock.BleClosed(peer, now);
            draining.Ble.Close();
        }
    }

    // conn has closed: drops it from the draining slot if it was there.
    private bool EndDraining(PeerConnection conn)
    {
        if (!drainingBle.TryGetValue(conn.PeerDeviceId, out var draining) || draining.Ble != conn) return false;
        if (!drainingBle.TryRemove(new KeyValuePair<string, DrainingLink>(conn.PeerDeviceId, draining))) return false;
        bleClock.BleClosed(conn.PeerDeviceId, DateTime.UtcNow);
        return true;
    }

    // ip, which replaced a BLE link still draining, has closed: the BLE link
    // takes its place again. False when there is none to take it.
    private bool PromoteDrained(PeerConnection ip)
    {
        string peer = ip.PeerDeviceId;
        if (!drainingBle.TryGetValue(peer, out var draining) || draining.Ip != ip) return false;
        if (!drainingBle.TryRemove(new KeyValuePair<string, DrainingLink>(peer, draining))) return false;
        if (stopping.IsCancellationRequested)
        {
            draining.Ble.Close(); // the engine is stopping: nothing takes it back
            return false;
        }
        if (draining.Ble.Closed.IsCancellationRequested) return false;
        if (!connectionsByDeviceId.TryAdd(peer, draining.Ble))
        {
            draining.Ble.Close(); // another link got there first
            return false;
        }
        Console.WriteLine($"[ble] the IP link to {DeviceLabel.ShortId(peer)} went - back on BLE");
        NotifyDevicesChanged();
        return true;
    }

    private void CloseDrainingLinks()
    {
        foreach (var draining in drainingBle.Values) draining.Ble.Close();
        drainingBle.Clear();
    }
}
