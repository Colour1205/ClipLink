using System.Runtime.InteropServices.WindowsRuntime;
using ClipboardDaemon.Ble;
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.Advertisement;

namespace ClipLink.Bluetooth;

// The ClipLink scan (design section 1): active, so scan responses (the token)
// come too, and filtered in the radio on the service UUID. Windows reports a
// scan response as an event of its own that the UUID filter would drop, so a
// second watcher takes those, filtered on a 0x21 section starting with the
// UUID. AdvertJoin puts the two together.
internal sealed class WinBleScanner : IDisposable
{
    private readonly object gate = new();
    private readonly AdvertJoin join = new();
    private readonly BleTrace trace = new();
    private BluetoothLEAdvertisementWatcher? adverts;
    private BluetoothLEAdvertisementWatcher? responses;

    public event Action<BleAdvert>? AdvertSeen;

    public void Start()
    {
        lock (gate)
        {
            adverts = Running(adverts) ? adverts : Restart(adverts, AdvertWatcher());
            responses = Running(responses) ? responses : Restart(responses, ResponseWatcher());
        }
    }

    public void Stop()
    {
        lock (gate)
        {
            Drop(adverts);
            Drop(responses);
            adverts = responses = null;
        }
        // The next scan logs its watchers' trouble afresh.
        foreach (string site in new[] { "start adverts", "start responses", "stop adverts", "stop responses" }) trace.Forget(site);
    }

    public void Dispose() => Stop();

    private static bool Running(BluetoothLEAdvertisementWatcher? watcher) =>
        watcher?.Status is BluetoothLEAdvertisementWatcherStatus.Started or BluetoothLEAdvertisementWatcherStatus.Created;

    private BluetoothLEAdvertisementWatcher Restart(BluetoothLEAdvertisementWatcher? old, BluetoothLEAdvertisementWatcher fresh)
    {
        if (old != null) trace.Changed($"start {NameOf(old)}", $"watcher {NameOf(old)} restarted (was {old.Status})");
        Drop(old);
        fresh.Received += OnReceived;
        fresh.Stopped += OnStopped;
        fresh.Start();
        return fresh;
    }

    private void Drop(BluetoothLEAdvertisementWatcher? watcher)
    {
        if (watcher == null) return;
        watcher.Received -= OnReceived;
        watcher.Stopped -= OnStopped;
        try { watcher.Stop(); } catch (Exception) { /* radio gone */ }
    }

    // Only stops this scanner didn't ask for (Drop unhooks first): the radio
    // went off, or the adapter aborted the scan. Start restarts it.
    private void OnStopped(BluetoothLEAdvertisementWatcher sender, BluetoothLEAdvertisementWatcherStoppedEventArgs args)
    {
        try
        {
            string name;
            lock (gate) name = NameOf(sender);
            trace.Changed($"stop {name}", $"watcher {name} stopped: {args.Error}");
        }
        catch (Exception) { /* logging only */ }
    }

    // Under gate.
    private string NameOf(BluetoothLEAdvertisementWatcher watcher) =>
        ReferenceEquals(watcher, adverts) ? "adverts" : ReferenceEquals(watcher, responses) ? "responses" : "old";

    private static BluetoothLEAdvertisementWatcher AdvertWatcher()
    {
        var watcher = new BluetoothLEAdvertisementWatcher { ScanningMode = BluetoothLEScanningMode.Active, AllowExtendedAdvertisements = true };
        watcher.AdvertisementFilter.Advertisement.ServiceUuids.Add(BleUuids.Service);
        return watcher;
    }

    private static BluetoothLEAdvertisementWatcher ResponseWatcher()
    {
        var watcher = new BluetoothLEAdvertisementWatcher { ScanningMode = BluetoothLEScanningMode.Active, AllowExtendedAdvertisements = true };
        watcher.AdvertisementFilter.BytePatterns.Add(new BluetoothLEAdvertisementBytePattern(
            AdvertPackets.ServiceData128Type, 0, BleUuids.ServiceLittleEndian().AsBuffer()));
        return watcher;
    }

    private void OnReceived(BluetoothLEAdvertisementWatcher sender, BluetoothLEAdvertisementReceivedEventArgs args)
    {
        try
        {
            var type = AddressType(args);
            DateTime now = DateTime.UtcNow;
            BleAdvert? advert;
            lock (gate)
            {
                advert = args.AdvertisementType == BluetoothLEAdvertisementType.ScanResponse
                    ? join.Response(args.BluetoothAddress, type, Token(args.Advertisement), now)
                    : HasService(args.Advertisement) ? join.Primary(args.BluetoothAddress, type, now) : null;
            }
            if (advert != null) AdvertSeen?.Invoke(advert);
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[ble] couldn't read an advert: {ex.GetType().Name}: {ex.Message}");
        }
    }

    private static bool HasService(BluetoothLEAdvertisement advertisement) =>
        advertisement.ServiceUuids.Contains(BleUuids.Service);

    private static byte[]? Token(BluetoothLEAdvertisement advertisement)
    {
        foreach (var section in advertisement.DataSections)
        {
            if (section.DataType != AdvertPackets.ServiceData128Type) continue;
            if (AdvertPackets.TokenFromServiceData(section.Data.ToArray()) is { } token) return token;
        }
        return null;
    }

    private static BleAddressType AddressType(BluetoothLEAdvertisementReceivedEventArgs args)
    {
        // Read from adverts since 19041; before that Windows finds the type itself.
        if (!OperatingSystem.IsWindowsVersionAtLeast(10, 0, 19041)) return BleAddressType.Unspecified;
        return args.BluetoothAddressType switch
        {
            BluetoothAddressType.Public => BleAddressType.Public,
            BluetoothAddressType.Random => BleAddressType.Random,
            _ => BleAddressType.Unspecified,
        };
    }
}
