using System.Net;
using System.Net.Sockets;
using ClipboardDaemon.Identity;
using ClipboardDaemon.Networking;

namespace ClipboardDaemon.Engine;

// Discoverability (see DiscoverabilityRule): the setting, whether the app's
// pairing view is on screen, and what the gates ask. Every gate asks
// VisibleToStrangers fresh, so a change applies to the next beacon and the
// next handshake with no restart.
public sealed partial class ClipLinkEngine
{
    private DiscoverabilityStore discoverabilityStore = null!;
    private volatile bool pairingScreenOpen;
    // What the last change left it at, to notice it turning hidden.
    private bool wasVisible = true;
    private readonly object visibilityGate = new();
    // Set while discovery runs, so the pairing view opening can beacon at once.
    private volatile Discovery? discovery;

    public Discoverability Discoverability
    {
        get { RequireStores(); return discoverabilityStore.Mode; }
    }

    public void SetDiscoverability(Discoverability mode)
    {
        RequireStores();
        discoverabilityStore.Set(mode);
        Console.WriteLine($"[discovery] discoverability: {DiscoverabilityStore.Format(mode)}");
        OnVisibilityChanged();
    }

    // The app's pairing view is on screen (open, and the window shown, not
    // minimised) or not. Opening it ends every quiet time, as LiftRequestQuiet
    // does: somebody is expecting requests now.
    public void SetPairingScreenOpen(bool open)
    {
        if (pairingScreenOpen == open) return;
        pairingScreenOpen = open;
        if (open) requestQuiet.Clear();
        OnVisibilityChanged();
    }

    private bool VisibleToStrangers() =>
        storesLoaded && DiscoverabilityRule.VisibleToStrangers(discoverabilityStore.Mode, pairingScreenOpen);

    // Not while IP with it is refused (simulated IP loss): an answer would
    // only have it dial.
    private bool ShouldAnswerBeacon(string deviceId) =>
        DiscoverabilityRule.ShouldAnswer(VisibleToStrangers(), trustStore.IsTrusted(deviceId), blockStore.IsBlocked(deviceId))
        && !ipLinks.Covers(deviceId, DateTime.UtcNow);

    // Turning visible beacons at once instead of up to 2 s later, so the
    // device the user is pairing with sees this PC straight away. Turning
    // hidden drops the request waiting for an answer, without a word to its
    // device: an "unpair" would wipe the trust the user's own new device has
    // already given. The dialog and the notification close (Abandoned).
    private void OnVisibilityChanged()
    {
        bool visible = VisibleToStrangers();
        lock (visibilityGate)
        {
            if (visible == wasVisible) return;
            wasVisible = visible;
        }
        if (visible)
        {
            discovery?.BeaconNow();
            return;
        }
        var abandoned = pairingState.TakePending();
        if (abandoned == null) return;
        Console.WriteLine($"[pair] hidden now - the request from {DeviceLabel.ShortId(abandoned.Value.conn.PeerDeviceId)} was dropped");
        abandoned.Value.conn.Close();
        RaisePairingResolved(abandoned.Value.conn.PeerDeviceId, PairingDecision.Abandoned);
    }

    // Where a hidden PC sends its beacon instead of broadcasting it: every
    // trusted, unblocked device's saved address and the LAN address its last
    // beacon came from. Without it two hidden devices would never hear each
    // other, and the off-LAN loop alone (the larger key only, every 30 s)
    // breaks when an address changes. IPv4 only: the discovery socket is.
    private IReadOnlyList<IPAddress> TrustedBeaconTargets()
    {
        var targets = new List<IPAddress>();
        foreach (var device in trustStore.GetAllTrustedDevices())
        {
            if (blockStore.IsBlocked(device.PublicKey)) continue;
            AddTarget(targets, device.Address);
            if (seenPeers.TryGetValue(device.PublicKey, out var seen)) AddTarget(targets, seen.LanAddress);
        }
        return targets;
    }

    private static void AddTarget(List<IPAddress> targets, string? address)
    {
        if (IPAddress.TryParse(address, out var ip) && ip.AddressFamily == AddressFamily.InterNetwork
            && !IPAddress.IsLoopback(ip) && !targets.Contains(ip))
        {
            targets.Add(ip);
        }
    }
}
