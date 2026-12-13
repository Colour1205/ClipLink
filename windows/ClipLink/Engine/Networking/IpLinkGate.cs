namespace ClipboardDaemon.Engine;

// Debug builds' Bluetooth-only mode (EngineOptions.BluetoothOnly): no IP link
// is made with a device that has BLE keys, so those devices link over BLE
// alone. Devices without BLE keys (older builds, new pairings) keep IP, so
// test builds can still be sent here. Refusals are logged once per device per
// LogEvery. Thread-safe.
internal sealed class IpLinkGate
{
    public static readonly TimeSpan LogEvery = TimeSpan.FromMinutes(1);
    private const int MaxLogged = 256;

    private readonly object gate = new();
    private readonly Dictionary<string, DateTime> lastLogged = new();

    private readonly Func<string, bool> hasBleKeys;

    public IpLinkGate(bool bluetoothOnly, Func<string, bool> hasBleKeys)
    {
        BluetoothOnly = bluetoothOnly;
        this.hasBleKeys = hasBleKeys;
        if (bluetoothOnly) Console.WriteLine("[ble] debug: Bluetooth only - IP links to Bluetooth devices are off");
    }

    public bool BluetoothOnly { get; }

    // True (and logged, rate-limited) when an IP link to or from this device
    // must not be made.
    public bool Refuses(string peerDeviceId, string what, DateTime? now = null)
    {
        if (!BluetoothOnly || !hasBleKeys(peerDeviceId)) return false;
        string who = DeviceLabel.ShortId(peerDeviceId);
        if (ShouldLog(who, now ?? DateTime.UtcNow)) Console.WriteLine($"[ble] debug: refused {what} IP link ({who})");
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
