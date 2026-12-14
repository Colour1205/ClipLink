namespace ClipboardDaemon.Ble;

// The salt of this PC's own advert token (docs/ble-wire.md, section 4): drawn
// when advertising starts, and again about every 10 minutes, but never while
// a central is connected (a new token restarts the advert). Reset when the
// advert stops, so the next start draws a fresh one. Not thread-safe: the BLE
// loop owns it.
public sealed class AdvertSalt
{
    public static readonly TimeSpan Every = TimeSpan.FromMinutes(10);

    private readonly Func<byte[]> draw;
    private byte[]? salt;
    private DateTime drawnAt;

    public AdvertSalt(Func<byte[]>? draw = null) => this.draw = draw ?? AdvertToken.NewSalt;

    // busy: a central is connected, so the salt stays as it is.
    public byte[] Current(DateTime now, bool busy)
    {
        if (salt == null || (!busy && now - drawnAt >= Every))
        {
            salt = draw();
            drawnAt = now;
        }
        return salt;
    }

    public void Reset() => salt = null;
}
