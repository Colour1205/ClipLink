using ClipboardDaemon.Ble;

namespace ClipLink.Bluetooth;

// This PC's BLE central for the engine's fallback (IBleCentral): the scanner
// and the GATT client. Windows is central only in v1.
internal sealed class WinBleCentral : IBleCentral, IDisposable
{
    private readonly WinBleScanner scanner = new();

    public WinBleCentral() => scanner.AdvertSeen += advert => AdvertSeen?.Invoke(advert);

    public event Action<BleAdvert>? AdvertSeen;

    public void StartScan()
    {
        try
        {
            scanner.Start();
        }
        catch (Exception ex)
        {
            // No LE adapter, or the radio is off: tried again next time.
            Console.WriteLine($"[ble] can't scan: {ex.GetType().Name}: {ex.Message}");
        }
    }

    public void StopScan() => scanner.Stop();

    public async Task<IBlePacketLink> ConnectAsync(BleAdvert advert, CancellationToken cancellationToken) =>
        await WinGattLink.OpenAsync(advert, cancellationToken);

    public void Dispose() => scanner.Dispose();
}
