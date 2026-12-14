using System.Collections.Concurrent;
using ClipboardDaemon.Ble;
using ClipboardDaemon.Networking;

namespace ClipboardDaemon.Engine;

// The BLE loop, and the fallback's central side (design sections 1 and 3),
// now the secondary path beside the peripheral (ClipLinkEngine.BlePeripheral,
// for phones that can't advertise). A trusted device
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
    private const int MaxBleDials = 2;

    // Replaced when the engine runs (TryRun), so the count starts then.
    private BleFallbackClock bleClock = new(DateTime.UtcNow);
    private readonly BleBackoff bleBackoff = new();
    private readonly ScanDuty scanDuty = new();
    private readonly object scanDutyGate = new();
    private readonly AddressCooldown bleCooldown = new();
    // Advertising addresses being dialled now, each with whether a token
    // matched (else it holds the tokenless budget).
    private readonly ConcurrentDictionary<ulong, bool> bleDialing = new();
    // Devices being dialled over BLE now: apart from connectingTo, so a BLE
    // dial never holds up an IP one.
    private readonly ConcurrentDictionary<string, byte> bleDialingPeers = new();
    private readonly TokenlessBudget tokenlessBudget = new();
    // The last rate measured on a BLE link per peer in this run: a new link's
    // picture cap starts from it.
    private readonly ConcurrentDictionary<string, double> bleRates = new();
    // Released to run the loop at once (an IP dial just failed).
    private readonly SemaphoreSlim bleWake = new(0, 1);

    // Runs while the engine does, if it has a central or a peripheral: the
    // scan, the advert, the standby slot and its silence rule, each tick.
    private async Task BleLoop(CancellationToken token)
    {
        var central = options.BleCentral;
        var peripheral = options.BlePeripheral;
        if (central == null && peripheral == null) return;
        if (central != null) central.AdvertSeen += OnBleAdvert;
        if (peripheral != null) peripheral.CentralArrived += OnCentralArrived;
        bool scanning = false;
        try
        {
            while (!token.IsCancellationRequested)
            {
                try
                {
                    scanning = BleTick(central, peripheral, scanning, DateTime.UtcNow);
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
            if (central != null)
            {
                central.AdvertSeen -= OnBleAdvert;
                try { central.StopScan(); } catch (Exception) { /* stopping */ }
            }
            if (peripheral != null)
            {
                peripheral.CentralArrived -= OnCentralArrived;
                try { peripheral.Advertise(null); } catch (Exception) { /* stopping */ }
            }
        }
    }

    // Starts or stops the scanner and the advert, ends drained links and
    // switches off silent IP links; returns whether it scans.
    private bool BleTick(IBleCentral? central, IBlePeripheral? peripheral, bool scanning, DateTime now)
    {
        bool scan = false;
        if (central != null)
        {
            var candidates = BleCandidates(now);
            lock (scanDutyGate) scan = scanDuty.ShouldScan(candidates.Count > 0, now);
            if (scan) central.StartScan();
            else if (scanning) central.StopScan();
            TraceBleCandidates(candidates, scan, now);
        }
        if (peripheral != null) AdvertiseTick(peripheral, now);
        DrainTick(now);
        StandbyTick(now);
        ipLinks.Tick(now);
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
                && !bleDialingPeers.ContainsKey(id)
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
            if (stopping.IsCancellationRequested) return;
            string? outcome = BleAdvertOutcome(advert, now, out string? target);
            TraceBleAdvert(advert, outcome ?? (target != null ? $"match {DeviceLabel.ShortId(target)}" : "tokenless"), now);
            if (outcome != null) return;
            lock (scanDutyGate) scanDuty.Hit(now);
            _ = Task.Run(() => DialBle(advert, target));
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[ble] couldn't handle an advert: {ex.GetType().Name}: {ex.Message}");
        }
    }

    // Null once a dial slot is reserved for advert (target: the token's
    // candidate, or null when tokenless); else why it is left alone.
    private string? BleAdvertOutcome(BleAdvert advert, DateTime now, out string? target)
    {
        target = null;
        if (now - advert.SeenAt > FreshAdvert) return "stale";
        if (bleCooldown.IsCooling(advert.Address, now)) return "cooldown";
        var candidates = BleCandidates(now);
        if (candidates.Count == 0) return "nocand";
        if (advert.Token != null)
        {
            // Not a candidate's: a stranger's, or a device already linked.
            target = candidates.FirstOrDefault(id => BleKeys.KeysOf(id).Any(key => AdvertToken.Matches(key, advert.Token)));
            if (target == null) return "stranger";
            tokenlessBudget.TokenMatched(now);
        }
        return TryReserveBleDial(advert, target, now) ? null : "budget";
    }

    // A dial slot for advert: at most MaxBleDials at once, one per address,
    // the token's candidate not being dialled already, and a tokenless one
    // within TokenlessBudget and AddressCooldown. ReleaseBleDial gives it back.
    private bool TryReserveBleDial(BleAdvert advert, string? target, DateTime now)
    {
        lock (bleDialing)
        {
            if (bleDialing.Count >= MaxBleDials || bleDialing.ContainsKey(advert.Address)) return false;
            if (target != null)
            {
                if (!bleDialingPeers.TryAdd(target, 0)) return false;
            }
            else
            {
                if (bleCooldown.IsCooling(advert.Address, now) || !tokenlessBudget.TryStart(now)) return false;
                bleCooldown.TryUse(advert.Address, now);
            }
            bleDialing[advert.Address] = target != null;
            return true;
        }
    }

    private void ReleaseBleDial(BleAdvert advert)
    {
        lock (bleDialing)
        {
            if (bleDialing.TryRemove(advert.Address, out bool tokened) && !tokened) tokenlessBudget.Done();
        }
    }

    // target: the candidate the token matched, already reserved in
    // bleDialingPeers; null for a tokenless advert, whose device is known only
    // after Ident. Whatever goes wrong, the link is closed unless the
    // handshake handed it on.
    private async Task DialBle(BleAdvert advert, string? target)
    {
        string? reserved = target;
        IBlePacketLink? link = null;
        BleStream? stream = null;
        bool handedOff = false;
        BleTrace.Line($"dialing {advert.Address:x12} target={(target != null ? DeviceLabel.ShortId(target) : "none")}");
        try
        {
            link = await ConnectBle(advert, target);
            if (link == null) return;
            stream = new BleStream(link);
            string? signer = null;
            string? peer = await IdentBle(stream, target, id => signer = id);
            if (peer == null)
            {
                Console.WriteLine($"[ble] Ident failed with {advert.Address:x12}");
                stream.Close(CloseReason.Ident);
                bleCooldown.Skip(advert.Address, DateTime.UtcNow);
                // Only a failure after a valid P1 is the peer's: a token alone
                // may be a stranger's replay of its advert.
                if (signer != null) bleBackoff.Failed(signer, DateTime.UtcNow);
                return;
            }
            BleTrace.Line($"Ident ok {DeviceLabel.ShortId(peer)}");
            if (peer != reserved)
            {
                bool candidate = BleCandidates(DateTime.UtcNow).Contains(peer);
                if (!candidate || !bleDialingPeers.TryAdd(peer, 0))
                {
                    BleTrace.Line($"{DeviceLabel.ShortId(peer)} at {advert.Address:x12} is {(candidate ? "being dialled already" : "not a candidate now")} - closed");
                    stream.Close(CloseReason.Normal); // linked already, or being dialled
                    return;
                }
                if (reserved != null) bleDialingPeers.TryRemove(reserved, out _);
                reserved = peer;
            }
            link.Identified();
            handedOff = await HandshakeBle(stream, peer);
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[ble] dial of {advert.Address:x12} failed: {ex.GetType().Name}: {ex.Message}");
        }
        finally
        {
            if (!handedOff)
            {
                if (stream != null) stream.Close(CloseReason.Normal);
                else link?.Dispose();
            }
            if (reserved != null) bleDialingPeers.TryRemove(reserved, out _);
            ReleaseBleDial(advert);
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
                if (attempt == 1)
                {
                    BleTrace.Line($"connect to {advert.Address:x12} failed, retrying once: {ex.GetType().Name}: {ex.Message}");
                    continue;
                }
                Console.WriteLine($"[ble] couldn't connect to {advert.Address:x12}: {ex.GetType().Name}: {ex.Message}");
                if (target != null) bleBackoff.Failed(target, DateTime.UtcNow);
                return null;
            }
        }
    }

    // Ident against every trusted device's keys, the token's device first.
    // p1Matched: told whose key signed P1.
    private async Task<string?> IdentBle(BleStream stream, string? target, Action<string> p1Matched)
    {
        if (BleKeys.KeyInUse is not { } ownKey) return null;
        var peerKeys = TrustedPeerKeys(target);
        if (peerKeys.Count == 0) return null;
        return await CentralIdent.RunAsync(stream, ownKey, peerKeys, stopping.Token, p1Matched);
    }

    // Every trusted, unblocked device's BLE keys (current, then previous),
    // first's before the rest.
    private List<PeerKey> TrustedPeerKeys(string? first = null)
    {
        var keys = BleKeys;
        return trustStore.GetAllTrustedDevices()
            .Select(device => device.PublicKey)
            .Where(id => !blockStore.IsBlocked(id))
            .OrderBy(id => id == first ? 0 : 1)
            .SelectMany(id => keys.KeysOf(id).Select(key => new PeerKey(id, key)))
            .ToList();
    }

    // The ClipLink handshake over the identified stream. Kept only when the
    // answer is the trusted device Ident found; strangers never get a request.
    // True once the stream is dealt with: handed on, or closed here. False
    // only when it throws.
    private async Task<bool> HandshakeBle(BleStream stream, string peer)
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
        catch (Exception ex)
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
            return true;
        }
        bleBackoff.Succeeded(peer);
        if (!bleOn)
        {
            conn.Close(); // switched off while it was being dialled
            return true;
        }
        conn.Disconnected += () =>
        {
            if (link.Rate?.BytesPerSecond is { } measured) bleRates[peer] = measured;
        };
        Console.WriteLine($"[ble] linked to {DeviceLabel.ShortId(peer)} over Bluetooth");
        HandleNewConnection(conn, null);
        return true;
    }
}
