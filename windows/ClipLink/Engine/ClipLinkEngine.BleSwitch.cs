namespace ClipboardDaemon.Engine;

// The user's Bluetooth switch (the app's Settings > Bluetooth). Off: no
// device is a BLE candidate, so the scanner stops and nothing is dialled,
// and the BLE links open now (live or draining) close. On again: the loop
// looks at once.
public sealed partial class ClipLinkEngine
{
    private volatile bool bleOn = true;

    public bool BluetoothOn => bleOn;

    public void SetBluetooth(bool on)
    {
        if (bleOn == on) return;
        bleOn = on;
        Console.WriteLine($"[ble] Bluetooth fallback {(on ? "on" : "off")}");
        if (on) WakeBle();
        else CloseBleLinks();
    }

    private void WakeBle()
    {
        try { bleWake.Release(); } catch (SemaphoreFullException) { /* already woken */ }
    }

    private void CloseBleLinks()
    {
        foreach (var conn in connectionsByDeviceId.Values.Where(OverBle).ToList()) conn.Close();
        CloseDrainingLinks();
    }
}
