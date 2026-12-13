using System.Collections.Concurrent;
using ClipboardDaemon.Networking;

namespace ClipboardDaemon.Engine;

// The standby slot: at most one BLE link per peer beside the one in the map.
// A BLE link an IP link replaced (design section 1, "Back to IP"), or one
// proven while IP was up, waits here out of the map, so normal traffic goes
// over IP. With a "ble-standby" peer it is parked (Standby): kept with no
// timer (docs/ble-wire.md, section 10.4). With an older peer it drains:
// DrainRule closes it once its line in flight is done and the IP link has been
// up 30 s, or at 60 s. Either way, when the map's IP link closes the BLE link
// goes back in the map with no reconnect.
public sealed partial class ClipLinkEngine
{
    private sealed record DrainingLink(PeerConnection Ble, DateTime Since, bool Standby);

    private readonly ConcurrentDictionary<string, DrainingLink> drainingBle = new();

    private static bool OverBle(PeerConnection conn) => conn.Link.Transport == LinkTransport.Ble;

    // Whether the peer has a link that isn't BLE. One on BLE only is still
    // dialled over IP, which then takes its place.
    private bool HasIpLink(string peer) => connectionsByDeviceId.TryGetValue(peer, out var conn) && !OverBle(conn);

    // previous was replaced by conn: parked or drained if it is BLE and conn
    // IP, else closed.
    private void Retire(PeerConnection previous, PeerConnection conn)
    {
        if (!LinkPrecedence.Drains(conn.Link.Transport, previous.Link.Transport))
        {
            previous.Close();
            return;
        }
        PutInSlot(previous);
        ShowIpAfterDebounce(conn);
        Console.WriteLine(previous.Standby
            ? $"[ble] {DeviceLabel.ShortId(conn.PeerDeviceId)} is back on IP - standby parked"
            : $"[ble] {DeviceLabel.ShortId(conn.PeerDeviceId)} is back on IP - the BLE link drains");
        // A parked link carries none of what was in flight on it; an older
        // peer's drain lets it finish.
        if (previous.Standby) ReleaseLinkWork(previous);
    }

    // ble goes to its peer's standby slot; one there already is closed (a
    // peer has one BLE link at most).
    private void PutInSlot(PeerConnection ble)
    {
        var slot = new DrainingLink(ble, DateTime.UtcNow, ble.Standby);
        drainingBle.AddOrUpdate(ble.PeerDeviceId, slot, (_, older) =>
        {
            if (older.Ble != ble) older.Ble.Close();
            return slot;
        });
    }

    // Whether conn waits in the slot as a parked standby.
    private bool IsParked(PeerConnection conn) =>
        drainingBle.TryGetValue(conn.PeerDeviceId, out var draining) && draining.Ble == conn && draining.Standby;

    // Closes the drained links whose time has come; a parked standby stays.
    // Run by the BLE loop.
    private void DrainTick(DateTime now)
    {
        foreach (var (peer, draining) in drainingBle)
        {
            if (!DrainRule.ShouldClose(draining.Ble.OutboxBusy, now - draining.Since, draining.Standby)) continue;
            if (!drainingBle.TryRemove(new KeyValuePair<string, DrainingLink>(peer, draining))) continue;
            bleClock.BleClosed(peer, now);
            draining.Ble.Close();
        }
    }

    // conn has closed: drops it from the slot if it was there.
    private bool EndDraining(PeerConnection conn)
    {
        if (!drainingBle.TryGetValue(conn.PeerDeviceId, out var draining) || draining.Ble != conn) return false;
        if (!drainingBle.TryRemove(new KeyValuePair<string, DrainingLink>(conn.PeerDeviceId, draining))) return false;
        bleClock.BleClosed(conn.PeerDeviceId, DateTime.UtcNow);
        return true;
    }

    // ip, the map's IP link to its peer, has closed: the BLE link in the slot
    // takes its place. A parked one then sends history_head, as any new link
    // does, and ip_lost when tellIpLost (this side found the loss). False when
    // there is none to take it.
    private bool PromoteDrained(PeerConnection ip, bool tellIpLost) =>
        !OverBle(ip) && PromoteSlot(ip.PeerDeviceId, ip, tellIpLost);

    // The BLE link in peer's slot goes into the map, which ip (if any) has
    // left.
    private bool PromoteSlot(string peer, PeerConnection? ip, bool tellIpLost)
    {
        if (!drainingBle.TryGetValue(peer, out var draining)) return false;
        if (!drainingBle.TryRemove(new KeyValuePair<string, DrainingLink>(peer, draining))) return false;
        if (stopping.IsCancellationRequested)
        {
            draining.Ble.Close(); // the engine is stopping: nothing takes it back
            return false;
        }
        if (draining.Ble.Closed.IsCancellationRequested) return false;
        if (!connectionsByDeviceId.TryAdd(peer, draining.Ble))
        {
            // Another link got there first. Beside an IP link that came back
            // (Park's check) the standby stays parked; otherwise it goes.
            if (ip == null && draining.Standby) PutInSlot(draining.Ble);
            else draining.Ble.Close();
            return false;
        }
        Console.WriteLine(ip != null
            ? $"[ble] the IP link to {DeviceLabel.ShortId(peer)} went - back on BLE"
            : $"[ble] {DeviceLabel.ShortId(peer)} has no IP link - the standby takes the map");
        if (draining.Standby) Promoted(draining.Ble, ip, tellIpLost);
        NotifyDevicesChanged();
        return true;
    }

    private void CloseDrainingLinks()
    {
        foreach (var draining in drainingBle.Values) draining.Ble.Close();
        drainingBle.Clear();
    }

    // Closes the peer's standby slot (unpair, block).
    private void CloseStandbyOf(string peer)
    {
        if (!drainingBle.TryRemove(peer, out var draining)) return;
        parkedHeads.TryRemove(draining.Ble, out _);
        draining.Ble.Close();
    }
}
