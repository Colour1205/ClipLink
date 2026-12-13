namespace ClipboardDaemon.Ble;

// "[ble]" log lines that track state, not ticks: Changed writes a site's line
// only when it differs from the last one written there, and Advert writes an
// address's line once per AdvertEvery unless its text changed. Never pass
// key bytes or full device ids (DeviceLabel.ShortId). Thread-safe.
public sealed class BleTrace
{
    public static readonly TimeSpan AdvertEvery = TimeSpan.FromSeconds(30);
    private const int MaxAddresses = 256;

    private readonly object gate = new();
    private readonly Dictionary<string, string> lastBySite = new();
    private readonly Dictionary<ulong, (string Text, DateTime At)> lastByAddress = new();

    public static void Line(string text) => Console.WriteLine($"[ble] {text}");

    public void Changed(string site, string text)
    {
        lock (gate)
        {
            if (lastBySite.TryGetValue(site, out var last) && last == text) return;
            lastBySite[site] = text;
        }
        Line(text);
    }

    // The next Changed for site writes whatever it gets.
    public void Forget(string site)
    {
        lock (gate) lastBySite.Remove(site);
    }

    public void Advert(ulong address, string text, DateTime now)
    {
        lock (gate)
        {
            if (lastByAddress.TryGetValue(address, out var last) && last.Text == text && now - last.At < AdvertEvery) return;
            if (lastByAddress.Count >= MaxAddresses) Prune(now);
            lastByAddress[address] = (text, now);
        }
        Line(text);
    }

    // Under gate.
    private void Prune(DateTime now)
    {
        foreach (ulong address in lastByAddress.Where(entry => now - entry.Value.At >= AdvertEvery).Select(entry => entry.Key).ToList())
        {
            lastByAddress.Remove(address);
        }
        if (lastByAddress.Count >= MaxAddresses) lastByAddress.Clear();
    }
}
