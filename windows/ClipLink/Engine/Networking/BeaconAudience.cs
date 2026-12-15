using System.Net;

namespace ClipboardDaemon.Networking;

// Who Discovery's beacons are for, asked fresh on every beacon so a change of
// Discoverability applies to the next one (see DiscoverabilityRule).
// IsVisible: broadcast to the whole network; when false, the beacon goes by
// unicast to HiddenTargets (trusted devices' addresses) only. ShouldAnswer:
// whether a beacon from this device id gets one sent back.
public sealed record BeaconAudience(
    Func<bool> IsVisible,
    Func<string, bool> ShouldAnswer,
    Func<IReadOnlyList<IPAddress>> HiddenTargets);
