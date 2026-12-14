namespace ClipboardDaemon.Ble;

// How many Tx notifications the PC keeps in flight to one central (see
// IBlePacketLink.MaxInFlight). Windows documents neither the order nor the
// concurrency of NotifyValueAsync, so this stays inside the phone's reorder
// window (ReorderBuffer.Window, section 6): a late one is parked there, a lost
// one is a hole that closes the stream. CLIPLINK_BLE_NOTIFY_WINDOW (1 to 8)
// sets it for a field test.
public static class NotifyWindow
{
    public const int Default = 4;
    public const string Variable = "CLIPLINK_BLE_NOTIFY_WINDOW";

    public static int From(string? value) =>
        int.TryParse(value, out int window) && window >= 1 && window <= ReorderBuffer.Window ? window : Default;
}
