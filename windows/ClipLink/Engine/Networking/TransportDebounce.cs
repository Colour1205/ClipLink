using System.Collections.Concurrent;

namespace ClipboardDaemon.Networking;

// The device row's transport icon (docs/ble-v2-plan.md, section 3.7): an IP
// link that took a BLE link's place still shows as Bluetooth until it has
// held the map for Delay, so an IP link that comes and goes doesn't flip the
// icon. It delays an icon, never data. Thread-safe.
public sealed class TransportDebounce
{
    public static readonly TimeSpan Delay = TimeSpan.FromSeconds(3);

    private readonly ConcurrentDictionary<object, DateTime> since = new();

    public void IpTookOver(object ip, DateTime now) => since[ip] = now;

    // Whether ip, the map's link, still shows as Bluetooth at now.
    public bool ShowsBle(object ip, DateTime now)
    {
        if (!since.TryGetValue(ip, out var at)) return false;
        if (now - at < Delay) return true;
        since.TryRemove(new KeyValuePair<object, DateTime>(ip, at));
        return false;
    }

    public void Forget(object ip) => since.TryRemove(ip, out _);
}
