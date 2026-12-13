namespace ClipboardDaemon.Engine;

// Debug builds' simulated Wi-Fi loss (ClipLink.exe --simulate-ip-loss <s>):
// for a while no IP link is made with a device that has BLE keys, so the hot
// standby and the switch to BLE and back can be tried without touching the
// phone's Wi-Fi. Devices without BLE keys keep IP. Off unless started.
// Refusals are logged once per device per LogEvery. Thread-safe.
internal sealed class IpLinkGate
{
    public static readonly TimeSpan LogEvery = TimeSpan.FromMinutes(1);
    private const int MaxLogged = 256;

    private readonly object gate = new();
    private readonly Dictionary<string, DateTime> lastLogged = new();
    private readonly Func<string, bool> hasBleKeys;
    private DateTime? until;

    public IpLinkGate(Func<string, bool> hasBleKeys) => this.hasBleKeys = hasBleKeys;

    // Whether IP is refused with this device now (it has BLE keys).
    public bool Covers(string peerDeviceId, DateTime now)
    {
        lock (gate) if (until is not { } end || now >= end) return false;
        return hasBleKeys(peerDeviceId);
    }

    public void Start(TimeSpan duration, DateTime now)
    {
        lock (gate)
        {
            until = now + duration;
            lastLogged.Clear();
        }
        Console.WriteLine($"[ble] debug: simulating IP loss for {(int)duration.TotalSeconds}s");
    }

    // Logs the end once it has come. Run by a loop now and then.
    public void Tick(DateTime now)
    {
        lock (gate)
        {
            if (until is not { } end || now < end) return;
            until = null;
        }
        Console.WriteLine("[ble] debug: simulated IP loss over");
    }

    // True (and logged, rate-limited) when an IP link to or from this device
    // must not be made.
    public bool Refuses(string peerDeviceId, string what, DateTime? now = null)
    {
        DateTime at = now ?? DateTime.UtcNow;
        if (!Covers(peerDeviceId, at)) return false;
        string who = DeviceLabel.ShortId(peerDeviceId);
        if (ShouldLog(who, at)) Console.WriteLine($"[ble] debug: refused {what} IP link ({who})");
        return true;
    }

    private bool ShouldLog(string who, DateTime now)
    {
        lock (gate)
        {
            if (lastLogged.TryGetValue(who, out var last) && now - last < LogEvery) return false;
            if (lastLogged.Count >= MaxLogged) lastLogged.Clear();
            lastLogged[who] = now;
            return true;
        }
    }
}
