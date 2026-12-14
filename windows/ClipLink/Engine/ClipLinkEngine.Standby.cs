using System.Collections.Concurrent;
using ClipboardDaemon.Ble;
using ClipboardDaemon.Networking;
using ClipboardDaemon.Storage;

namespace ClipboardDaemon.Engine;

// The hot standby (docs/ble-wire.md, section 10): with a "ble-standby" peer a
// BLE link proven while IP is up is parked in the standby slot beside it,
// carrying only pings, dual-sent entry and delete lines and ip_lost. When the
// IP link closes, for any reason, the standby takes its place at once
// (PromoteDrained), sends ip_lost when this side found the loss, then
// history_head. What finds it: a local address gone (NetWatch), the peer's ip_lost,
// or IP silent while the standby still hears the peer (StandbyTick).
public sealed partial class ClipLinkEngine
{
    // IP links closed because the peer said ip_lost: none is sent back.
    private readonly ConcurrentDictionary<PeerConnection, byte> quietIpCloses = new();

    // How many keys a delta head lists (see SendHead): a few KB, so a live
    // line waits at most about 100 ms behind it on BLE.
    internal const int PromotedHeadKeys = 20;
    private readonly SenderOrder senderOrder = new();
    // The last head each peer was sent (see SendHead).
    private HeadMarks headMarks = new();

    // A history_head that came on a parked link, waiting for its promotion
    // (section 10.4): the peer promoted first, or has no IP link.
    private readonly ConcurrentDictionary<PeerConnection, string> parkedHeads = new();

    // conn, a BLE link to a peer on IP, waits in the standby slot. Taken into
    // the map at once if the IP link went while it was being decided.
    private void Park(PeerConnection conn)
    {
        PutInSlot(conn);
        BleTrace.Line($"standby parked {DeviceLabel.ShortId(conn.PeerDeviceId)}");
        if (!HasIpLink(conn.PeerDeviceId)) PromoteSlot(conn.PeerDeviceId, ip: null, tellIpLost: false);
    }

    // ble took the map's place of ip (null: no IP link was there). ip_lost
    // goes first: a history_head of tens of KB takes seconds over BLE, and
    // the stream sends one line at a time.
    private void Promoted(PeerConnection ble, PeerConnection? ip, bool tellIpLost)
    {
        BleTrace.Line($"promoted {DeviceLabel.ShortId(ble.PeerDeviceId)}");
        if (tellIpLost && ip != null) SendIpLost(ble, ip);
        try
        {
            SendHistory(ble, promoted: true);
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[ble] couldn't send history to {DeviceLabel.ShortId(ble.PeerDeviceId)}: {ex.Message}");
        }
        RunParkedHead(ble);
    }

    // The peer's history_head on a parked link is kept (the newest wins) and
    // handled once the link is promoted; dropped if it never is.
    private void KeepParkedHead(string payload, PeerConnection conn)
    {
        parkedHeads[conn] = payload;
        BleTrace.Line($"kept history_head from {DeviceLabel.ShortId(conn.PeerDeviceId)} until promotion");
        if (IsParked(conn)) return;
        // Promoted or closed meanwhile.
        if (connectionsByDeviceId.TryGetValue(conn.PeerDeviceId, out var mapped) && mapped == conn) RunParkedHead(conn);
        else parkedHeads.TryRemove(conn, out _);
    }

    // A version 2 head. On a promoted standby whose peer surely heard an
    // earlier head (HeadMarks.DeltaBase) it is a delta: the tombstones
    // recorded since that head and the newest PromotedHeadKeys keys. The
    // parked link already carried the live entries and deletes, and
    // receivers read both lists as "at most" (docs/ble-wire.md, section 10.4).
    // On a BLE link it goes behind live lines.
    private void SendHead(PeerConnection conn, bool promoted)
    {
        long now = Environment.TickCount64;
        long? since = promoted ? headMarks.DeltaBase(conn.PeerDeviceId, now) : null;
        var (head, mark) = historyAccess.SyncHead(SyncFor(conn), since, since == null ? HistoryHead.MaxKeys : PromotedHeadKeys);
        SendEnvelope(conn, "history_head", Wire.Envelope("history_head", head), OverBle(conn) ? OutboxLane.History : OutboxLane.Live);
        headMarks.Sent(conn.PeerDeviceId, conn, mark, now);
        // Gone meanwhile: its Disconnected handler may have noted the close first.
        if (conn.IsDisconnected) headMarks.Closed(conn, now);
        if (since != null) BleTrace.Line($"delta head to {DeviceLabel.ShortId(conn.PeerDeviceId)}: {head.Keys.Count} keys, {head.Deleted.Count} deleted");
    }

    private void RunParkedHead(PeerConnection ble)
    {
        if (parkedHeads.TryRemove(ble, out var head)) HandleHistoryHead(head, ble);
    }

    private static void SendIpLost(PeerConnection ble, PeerConnection ip)
    {
        SendEnvelope(ble, IpLostMessage.Type, Wire.Envelope(IpLostMessage.Type, IpLostMessage.Serialize(ip.SessionTag)));
        BleTrace.Line($"ip_lost sent to {DeviceLabel.ShortId(ble.PeerDeviceId)}");
    }

    // Whether ip, which has just closed, should be named in an ip_lost: not
    // when the peer closed it or told this side it was lost.
    private bool TellsIpLost(PeerConnection ip) =>
        !quietIpCloses.TryRemove(ip, out _) && !ip.EndedByPeer && !OverBle(ip);

    // The peer's ip_lost: its IP link with this tag closes, which promotes the
    // standby. Never answered with one.
    private void HandleIpLost(string payload, PeerConnection conn)
    {
        string from = DeviceLabel.ShortId(conn.PeerDeviceId);
        if (!conn.Standby || IpLostMessage.Parse(payload) is not { } tag)
        {
            BleTrace.Line($"ip_lost from {from} ignored: {(conn.Standby ? "unparsable" : "nocap")}");
            return;
        }
        BleTrace.Line($"ip_lost recv from {from}");
        if (!connectionsByDeviceId.TryGetValue(conn.PeerDeviceId, out var ip) || OverBle(ip) || ip.SessionTag != tag)
        {
            BleTrace.Line($"ip_lost from {from} names no open IP link");
            return;
        }
        quietIpCloses[ip] = 0;
        ip.Close();
    }

    // Also sends a live entry or a delete on every parked standby that takes
    // it, when the sealed line is small enough (section 10.5).
    private void DualSend(string type, ReadOnlyMemory<byte> envelope, Func<PeerConnection, bool> takes)
    {
        if (!StandbySignals.DualSendable(type, StandbySignals.SealedLineBytes(envelope.Length))) return;
        foreach (var draining in drainingBle.Values.Where(draining => draining.Standby && takes(draining.Ble)).ToList())
        {
            SendEnvelope(draining.Ble, type, envelope);
        }
    }

    // What a parked link handles; a history_head waits (KeepParkedHead) and
    // anything else on it is dropped. "unpair" counts whichever slot it came in.
    private static bool ParkedTakes(string type) => type is "entry" or "delete" or "unpair" or IpLostMessage.Type;

    // Closes each IP link that has gone silent while its peer's standby still
    // hears it. Run by the BLE loop every second or so.
    private void StandbyTick(DateTime now)
    {
        foreach (var (peer, draining) in drainingBle)
        {
            if (!draining.Standby || !connectionsByDeviceId.TryGetValue(peer, out var ip) || OverBle(ip)) continue;
            TimeSpan ipSilent = ip.SilentFor(now);
            if (!StandbySignals.IpLooksDead(ipSilent, draining.Ble.SilentFor(now))) continue;
            Console.WriteLine($"[ble] the IP link to {DeviceLabel.ShortId(peer)} is silent {ipSilent.TotalSeconds:0.0}s while Bluetooth hears it - switching");
            ip.Close();
        }
    }

    private NetWatch? netWatch;

    // Under stateGate, as the engine runs. Loopback-only engines (tests) have
    // no network to lose.
    private void WatchNetwork()
    {
        if (!options.LoopbackOnly) netWatch ??= new NetWatch(CloseLinksOnGoneAddresses);
    }

    // This PC's addresses changed: each IP link whose local address went closes.
    private void CloseLinksOnGoneAddresses()
    {
        var up = NetWatch.UpAddresses();
        foreach (var conn in connectionsByDeviceId.Values.Where(conn => conn.LocalAddress is { } local && NetWatch.IsGone(local, up)).ToList())
        {
            Console.WriteLine($"[net] this PC's address for {DeviceLabel.ShortId(conn.PeerDeviceId)} went - its IP link closes");
            conn.Close();
        }
    }
}
