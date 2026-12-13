namespace ClipboardDaemon.Ble;

// Advertising addresses left alone for a while (design section 1): a
// tokenless advertiser gets one Ident try per Span, and an address whose
// Ident failed is skipped for Span. Peers rotate addresses, so entries are
// dropped once expired. Thread-safe.
public sealed class AddressCooldown
{
    public static readonly TimeSpan Span = TimeSpan.FromMinutes(2);

    private readonly object gate = new();
    private readonly Dictionary<ulong, DateTime> until = new();

    // True, and starts the cooldown, when address isn't cooling down.
    public bool TryUse(ulong address, DateTime now)
    {
        lock (gate)
        {
            Prune(now);
            if (until.ContainsKey(address)) return false;
            until[address] = now + Span;
            return true;
        }
    }

    public void Skip(ulong address, DateTime now)
    {
        lock (gate) until[address] = now + Span;
    }

    public bool IsCooling(ulong address, DateTime now)
    {
        lock (gate) return until.TryGetValue(address, out var end) && now < end;
    }

    // Under gate.
    private void Prune(DateTime now)
    {
        foreach (ulong address in until.Where(entry => entry.Value <= now).Select(entry => entry.Key).ToList()) until.Remove(address);
    }
}
