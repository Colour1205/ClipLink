namespace ClipboardDaemon.Ble;

// How often a tokenless advert may be dialled, whatever its address: one
// such dial at a time, one start per Every, and none while a candidate's
// token was seen within Every (token-matched dials go first). A stranger
// advertising the ClipLink UUID from rotating addresses then can't keep the
// central busy; AddressCooldown still limits each address. Thread-safe.
public sealed class TokenlessBudget
{
    public static readonly TimeSpan Every = TimeSpan.FromSeconds(10);

    private readonly object gate = new();
    private bool running;
    private DateTime lastStart = DateTime.MinValue;
    private DateTime lastToken = DateTime.MinValue;

    // A candidate's token was seen.
    public void TokenMatched(DateTime now)
    {
        lock (gate) lastToken = now;
    }

    // True, and counts the dial as running, when one may start now.
    public bool TryStart(DateTime now)
    {
        lock (gate)
        {
            if (running || now - lastStart < Every || now - lastToken < Every) return false;
            running = true;
            lastStart = now;
            return true;
        }
    }

    public void Done()
    {
        lock (gate) running = false;
    }
}
