using ClipboardDaemon.Ble;

namespace ClipboardDaemon.Engine;

// What the BLE fallback logs about its own state: the start, the candidate
// set and scan, and what became of each advert (BleTrace dedupes them).
public sealed partial class ClipLinkEngine
{
    private readonly BleTrace bleTrace = new();

    private void TraceBleStart() =>
        BleTrace.Line($"start: on={Flag(bleOn)} central={(options.BleCentral != null ? "y" : "n")} peripheral={(options.BlePeripheral != null ? "y" : "n")} ownGen={bleKeyStore.Newest.Gen}");

    // On change only. With no candidates, why each trusted device isn't one.
    private void TraceBleCandidates(List<string> candidates, bool scan, DateTime now)
    {
        string text = $"candidates=[{string.Join(", ", candidates.Select(DeviceLabel.ShortId))}] scan={Flag(scan)}";
        if (candidates.Count == 0) text += $" ({BleMissReasons(now)})";
        bleTrace.Changed("candidates", text);
    }

    private string BleMissReasons(DateTime now)
    {
        if (!bleOn) return "off";
        var keys = BleKeys;
        if (keys.KeyInUse == null) return "noOwnKey";
        var reasons = trustStore.GetAllTrustedDevices()
            .Select(device => device.PublicKey)
            .Select(id => $"{DeviceLabel.ShortId(id)}: {BleMissReason(id, keys, now)}")
            .ToList();
        return reasons.Count == 0 ? "no trusted devices" : string.Join("; ", reasons);
    }

    // The first BleCandidates condition the device fails.
    private string BleMissReason(string id, IBleKeys keys, DateTime now)
    {
        if (connectionsByDeviceId.ContainsKey(id)) return "linked";
        if (drainingBle.ContainsKey(id)) return "draining";
        if (bleDialingPeers.ContainsKey(id)) return "connecting";
        if (blockStore.IsBlocked(id)) return "blocked";
        if (keys.KeysOf(id).Count == 0) return "keys=0";
        if (!bleClock.IsDue(id, now)) return "notDue";
        if (bleBackoff.IsWaiting(id, now)) return "backoff";
        return "candidate";
    }

    // outcome: match <id>, stranger, cooldown, nocand, budget, stale, tokenless.
    private void TraceBleAdvert(BleAdvert advert, string outcome, DateTime now) =>
        bleTrace.Advert(advert.Address, $"advert {advert.Address:x12} token={(advert.Token != null ? "y" : "n")} -> {outcome}", now);

    private static string Flag(bool value) => value ? "true" : "false";
}
