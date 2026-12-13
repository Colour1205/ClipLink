using System.Collections.Concurrent;
using ClipboardDaemon.Ble;
using ClipboardDaemon.Networking;

namespace ClipboardDaemon.Engine;

// The BLE fallback, central side (design sections 1 and 3). A trusted device
// with BLE keys and no link for 20 s (BleFallbackClock), and not in backoff,
// is a candidate. While one exists the scanner runs (ScanDuty). An advert
// whose token matches a candidate's key is dialled; a tokenless one gets an
// Ident try now and then (AddressCooldown). This PC is central only, so it
// dials whatever the key order. The link then runs Ident, the ordinary
// handshake (strangers refused, and the device must be the one Ident found)
// and the ordinary lines, as a BLE link (LinkPolicy).
public sealed partial class ClipLinkEngine
{
    private static readonly TimeSpan BleTickEvery = TimeSpan.FromSeconds(1);
    private static readonly TimeSpan BleConnectTimeout = TimeSpan.FromSeconds(15);
    private static readonly TimeSpan FreshAdvert = TimeSpan.FromSeconds(10);

    // Replaced when the engine runs (TryRun), so the count starts then.
    private BleFallbackClock bleClock = new(DateTime.UtcNow);
    private readonly BleBackoff bleBackoff = new();
    private readonly ScanDuty scanDuty = new();
    private readonly object scanDutyGate = new();
    private readonly AddressCooldown bleCooldown = new();
    // Advertising addresses being dialled now.
    private readonly ConcurrentDictionary<ulong, byte> bleDialing = new();
    // The last rate measured on a BLE link per peer in this run: a new link's
    // picture cap starts from it.
    private readonly ConcurrentDictionary<string, double> bleRates = new();
    // Released to run the loop at once (an IP dial just failed).
    private readonly SemaphoreSlim bleWake = new(0, 1);

    private IBleKeys BleKeys => options.BleKeys ?? NoBleKeys.Instance;

    private async Task BleLoop(CancellationToken token)
    {
        if (options.BleCentral is not { } central) return;
        central.AdvertSeen += OnBleAdvert;
        bool scanning = false;
        try
        {
            while (!token.IsCancellationRequested)
            {
                try
                {
                    scanning = BleTick(central, scanning, DateTime.UtcNow);
                }
                catch (Exception ex)
                {
                    Console.WriteLine($"[ble] check failed, trying again: {ex.GetType().Name}: {ex.Message}");
                }
                try
                {
                    await bleWake.WaitAsync(BleTickEvery, token);
                }
                catch (OperationCanceledException)
                {
                    break;
                }
            }
        }
        finally
        {
            central.AdvertSeen -= OnBleAdvert;
            try { central.StopScan(); } catch (Exception) { /* stopping */ }
        }
    }

    // Starts or stops the scanner and ends drained links; returns whether it scans.
    private bool BleTick(IBleCentral central, bool scanning, DateTime now)
    {
        bool scan;
        bool haveCandidates = BleCandidates(now).Count > 0;
        lock (scanDutyGate) scan = scanDuty.ShouldScan(haveCandidates, now);
        if (scan) central.StartScan();
        else if (scanning) central.StopScan();
        DrainTick(now);
        return scan;
    }

    // An IP dial to peer failed: its BLE clock runs, and the loop looks now.
    private void BleIpFailed(string peer)
    {
        if (options.BleCentral == null) return;
        bleClock.IpFailed(peer, DateTime.UtcNow);
        WakeBle();
    }

    private List<string> BleCandidates(DateTime now)
    {
        var keys = BleKeys;
        if (!bleOn || keys.KeyInUse == null) return new List<string>();
        return trustStore.GetAllTrustedDevices()
            .Select(device => device.PublicKey)
            .Where(id => !connectionsByDeviceId.ContainsKey(id)
                && !drainingBle.ContainsKey(id)
                && !connectingTo.ContainsKey(id)
                && !blockStore.IsBlocked(id)
                && keys.KeysOf(id).Count > 0
                && bleClock.IsDue(id, now)
                && !bleBackoff.IsWaiting(id, now))
            .ToList();
    }

    // On the scanner's thread: quick, and never throws.
    private void OnBleAdvert(BleAdvert advert)
    {
        try
        {
            DateTime now = DateTime.UtcNow;
            if (stopping.IsCancellationRequested || now - advert.SeenAt > FreshAdvert) return;
            if (bleCooldown.IsCooling(advert.Address, now)) return;
            var candidates = BleCandidates(now);
            if (candidates.Count == 0) return;
            string? target = null;
            if (advert.Token != null)
            {
                // Not a candidate's: a stranger's, or a device already linked.
                target = candidates.FirstOrDefault(id => BleKeys.KeysOf(id).Any(key => AdvertToken.Matches(key, advert.Token)));
                if (target == null) return;
            }
            else if (!bleCooldown.TryUse(advert.Address, now))
            {
                return;
            }
            lock (scanDutyGate) scanDuty.Hit(now);
            if (!bleDialing.TryAdd(advert.Address, 0)) return;
            if (target != null && !connectingTo.TryAdd(target, 0))
            {
                bleDialing.TryRemove(advert.Address, out _);
                return;
            }
            _ = Task.Run(() => DialBle(advert, target));
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[ble] couldn't handle an advert: {ex.GetType().Name}: {ex.Message}");
        }
    }

    // target: the candidate the token matched, already reserved in
    // connectingTo; null for a tokenless advert, whose device is known only
    // after Ident.
    private async Task DialBle(BleAdvert advert, string? target)
    {
        string? reserved = target;
        try
        {
            if (await ConnectBle(advert, target) is not { } link) return;
            var stream = new BleStream(link);
            string? peer = await IdentBle(stream, target);
            if (peer == null)
            {
                Console.WriteLine($"[ble] Ident failed with {advert.Address:x12}");
                stream.Close(CloseReason.Ident);
                bleCooldown.Skip(advert.Address, DateTime.UtcNow);
                if (target != null) bleBackoff.Failed(target, DateTime.UtcNow);
                return;
            }
            if (peer != reserved)
            {
                if (!BleCandidates(DateTime.UtcNow).Contains(peer) || !connectingTo.TryAdd(peer, 0))
                {
                    stream.Close(CloseReason.Normal); // linked already, or being dialled
                    return;
                }
                if (reserved != null) connectingTo.TryRemove(reserved, out _);
                reserved = peer;
            }
            link.Identified();
            await HandshakeBle(stream, peer);
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[ble] dial of {advert.Address:x12} failed: {ex.GetType().Name}: {ex.Message}");
        }
        finally
        {
            if (reserved != null) connectingTo.TryRemove(reserved, out _);
            bleDialing.TryRemove(advert.Address, out _);
        }
    }

    // A connect error is retried once at once; only the second counts.
    private async Task<IBlePacketLink?> ConnectBle(BleAdvert advert, string? target)
    {
        var central = options.BleCentral!;
        for (int attempt = 1; ; attempt++)
        {
            try
            {
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(stopping.Token);
                timeout.CancelAfter(BleConnectTimeout);
                return await central.ConnectAsync(advert, timeout.Token);
            }
            catch (Exception ex) when (!stopping.IsCancellationRequested)
            {
                if (attempt == 1) continue;
                Console.WriteLine($"[ble] couldn't connect to {advert.Address:x12}: {ex.GetType().Name}: {ex.Message}");
                if (target != null) bleBackoff.Failed(target, DateTime.UtcNow);
                return null;
            }
        }
    }

    // Ident against every trusted device's keys, the token's device first.
    private async Task<string?> IdentBle(BleStream stream, string? target)
    {
        var keys = BleKeys;
        if (keys.KeyInUse is not { } ownKey) return null;
        var peerKeys = trustStore.GetAllTrustedDevices()
            .Select(device => device.PublicKey)
            .Where(id => !blockStore.IsBlocked(id))
            .OrderBy(id => id == target ? 0 : 1)
            .SelectMany(id => keys.KeysOf(id).Select(key => new PeerKey(id, key)))
            .ToList();
        if (peerKeys.Count == 0) return null;
        return await CentralIdent.RunAsync(stream, ownKey, peerKeys, stopping.Token);
    }

    // The ClipLink handshake over the identified stream. Kept only when the
    // answer is the trusted device Ident found; strangers never get a request.
    private async Task HandshakeBle(BleStream stream, string peer)
    {
        var link = LinkPolicy.Ble(new LinkRate(bleRates.TryGetValue(peer, out double rate) ? rate : null));
        PeerConnection? conn = null;
        try
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(stopping.Token);
            timeout.CancelAfter(HandshakeTimeout);
            conn = await PeerConnection.CreateAsync(new BleLinkTransport(stream), identity, trustStore, passphraseKeyStore, deviceName.Current,
                isBlocked: blockStore.IsBlocked, protocol: options.Protocol, caps: options.Caps, cancellationToken: timeout.Token,
                acceptsStrangers: () => false, link: link);
        }
        catch (Exception ex) when (ex is OperationCanceledException or IOException)
        {
            Console.WriteLine($"[ble] handshake with {DeviceLabel.ShortId(peer)} didn't finish: {ex.GetType().Name}");
        }
        bool trusted = conn != null && conn.WasAlreadyTrusted && !conn.NewlyTrustedViaPassphrase && trustStore.IsTrusted(conn.PeerDeviceId);
        if (conn == null || conn.PeerDeviceId != peer || !trusted)
        {
            if (conn != null) Console.WriteLine($"[ble] the handshake didn't match Ident ({DeviceLabel.ShortId(peer)}) - closed");
            if (conn != null) conn.Close();
            else stream.Close(CloseReason.Normal);
            bleBackoff.Failed(peer, DateTime.UtcNow);
            return;
        }
        bleBackoff.Succeeded(peer);
        if (!bleOn)
        {
            conn.Close(); // switched off while it was being dialled
            return;
        }
        conn.Disconnected += () =>
        {
            if (link.Rate?.BytesPerSecond is { } measured) bleRates[peer] = measured;
        };
        Console.WriteLine($"[ble] linked to {DeviceLabel.ShortId(peer)} over Bluetooth");
        HandleNewConnection(conn, null);
    }
}
