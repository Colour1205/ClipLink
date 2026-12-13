using ClipboardDaemon.Networking;

namespace ClipboardDaemon.Engine;

// Debug builds' simulated Wi-Fi loss (ClipLink.exe --simulate-ip-loss <s>,
// IpLinkGate): the IP links to devices with BLE keys close as if Wi-Fi had
// gone, and for a while no IP link with them is made. The phone must not see
// a link come up at all, or it would hand its traffic to it each time it
// redials: so beacons go unanswered, a dial from a covered device's known
// address is closed before the handshake, and any other is refused in the
// handshake as a blocked device would be.
public sealed partial class ClipLinkEngine
{
    public void SimulateIpLoss(TimeSpan duration)
    {
        ipLinks.Start(duration, DateTime.UtcNow);
        foreach (var conn in connectionsByDeviceId.Values.Where(conn => !OverBle(conn) && ipLinks.Covers(conn.PeerDeviceId, DateTime.UtcNow)).ToList())
        {
            conn.Close();
        }
    }

    // isBlocked for a TCP handshake: blocked, or IP with the device is refused
    // for now (logged, rate-limited). what: "incoming", "outgoing", "pairing".
    private Func<string, bool> RefusesOverIp(string what) =>
        id => blockStore.IsBlocked(id) || ipLinks.Refuses(id, what);

    // Whether a TCP connection from this address is one of a covered device's.
    private bool IpLossCoversAddress(string? remoteAddress)
    {
        if (remoteAddress == null) return false;
        DateTime now = DateTime.UtcNow;
        foreach (var device in trustStore.GetAllTrustedDevices())
        {
            bool known = device.Address == remoteAddress
                || (seenPeers.TryGetValue(device.PublicKey, out var seen) && seen.LanAddress == remoteAddress);
            if (known && ipLinks.Refuses(device.PublicKey, "incoming", now)) return true;
        }
        return false;
    }
}
