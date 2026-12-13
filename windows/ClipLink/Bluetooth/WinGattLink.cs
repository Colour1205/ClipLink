using System.Runtime.InteropServices.WindowsRuntime;
using ClipboardDaemon.Ble;
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.GenericAttributeProfile;
using Windows.Storage.Streams;

namespace ClipLink.Bluetooth;

// One GATT client connection to a ClipLink peripheral, as packets
// (IBlePacketLink): writes without response to Rx, notifications from Tx.
// Opened from a fresh advert by address and address type, services found
// uncached, Tx subscribed before anything is written. Dispose lets go of the
// device and session, so Windows drops the connection.
internal sealed class WinGattLink : IBlePacketLink
{
    private const int AttHeader = 3;
    private const int DefaultValueMax = 20;

    private readonly BluetoothLEDevice device;
    private readonly GattSession session;
    private readonly GattDeviceService service;
    private readonly GattCharacteristic rx;
    private readonly GattCharacteristic tx;
    private readonly CancellationTokenSource disposed = new();
    private int dropped;

    private WinGattLink(BluetoothLEDevice device, GattSession session, GattDeviceService service, GattCharacteristic rx, GattCharacteristic tx)
    {
        this.device = device;
        this.session = session;
        this.service = service;
        this.rx = rx;
        this.tx = tx;
    }

    public event Action<byte[]>? PacketReceived;
    public event Action? Dropped;

    public int ValueMax
    {
        get
        {
            try
            {
                return Math.Max(DefaultValueMax, session.MaxPduSize - AttHeader);
            }
            catch (Exception)
            {
                return DefaultValueMax;
            }
        }
    }

    public static async Task<WinGattLink> OpenAsync(BleAdvert advert, CancellationToken cancellationToken)
    {
        var device = await OpenDevice(advert, cancellationToken)
            ?? throw new IOException("The Bluetooth device isn't there.");
        GattSession? session = null;
        GattDeviceService? service = null;
        try
        {
            session = await GattSession.FromDeviceIdAsync(device.BluetoothDeviceId).AsTask(cancellationToken);
            var services = await device.GetGattServicesForUuidAsync(BleUuids.Service, BluetoothCacheMode.Uncached).AsTask(cancellationToken);
            if (services.Status != GattCommunicationStatus.Success || services.Services.Count == 0)
            {
                throw new IOException($"No ClipLink service ({services.Status}).");
            }
            service = services.Services[0];
            foreach (var other in services.Services.Skip(1)) other.Dispose();
            var rx = await Characteristic(service, BleUuids.Rx, cancellationToken);
            var tx = await Characteristic(service, BleUuids.Tx, cancellationToken);
            var link = new WinGattLink(device, session, service, rx, tx);
            await link.SubscribeAsync(cancellationToken);
            return link;
        }
        catch
        {
            service?.Dispose();
            session?.Dispose();
            device.Dispose();
            throw;
        }
    }

    public async Task WriteAsync(ReadOnlyMemory<byte> packet, CancellationToken cancellationToken)
    {
        using var both = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken, disposed.Token);
        var result = await rx.WriteValueWithResultAsync(packet.ToArray().AsBuffer(), GattWriteOption.WriteWithoutResponse)
            .AsTask(both.Token);
        if (result.Status != GattCommunicationStatus.Success)
        {
            throw new IOException($"A Bluetooth write failed ({result.Status}).");
        }
    }

    public void Identified()
    {
        try
        {
            session.MaintainConnection = true;
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[ble] couldn't keep the connection: {ex.Message}");
        }
    }

    public void Dispose()
    {
        if (disposed.IsCancellationRequested) return;
        disposed.Cancel();
        tx.ValueChanged -= OnValueChanged;
        device.ConnectionStatusChanged -= OnConnectionStatusChanged;
        try { session.MaintainConnection = false; } catch (Exception) { /* gone */ }
        session.Dispose();
        service.Dispose();
        device.Dispose();
    }

    private async Task SubscribeAsync(CancellationToken cancellationToken)
    {
        tx.ValueChanged += OnValueChanged;
        device.ConnectionStatusChanged += OnConnectionStatusChanged;
        var result = await tx.WriteClientCharacteristicConfigurationDescriptorWithResultAsync(
            GattClientCharacteristicConfigurationDescriptorValue.Notify).AsTask(cancellationToken);
        if (result.Status != GattCommunicationStatus.Success)
        {
            tx.ValueChanged -= OnValueChanged;
            device.ConnectionStatusChanged -= OnConnectionStatusChanged;
            throw new IOException($"Couldn't subscribe to ClipLink notifications ({result.Status}).");
        }
    }

    private static async Task<BluetoothLEDevice?> OpenDevice(BleAdvert advert, CancellationToken cancellationToken)
    {
        if (advert.AddressType == BleAddressType.Unspecified)
        {
            return await BluetoothLEDevice.FromBluetoothAddressAsync(advert.Address).AsTask(cancellationToken);
        }
        var type = advert.AddressType == BleAddressType.Random ? BluetoothAddressType.Random : BluetoothAddressType.Public;
        return await BluetoothLEDevice.FromBluetoothAddressAsync(advert.Address, type).AsTask(cancellationToken);
    }

    private static async Task<GattCharacteristic> Characteristic(GattDeviceService service, Guid uuid, CancellationToken cancellationToken)
    {
        var found = await service.GetCharacteristicsForUuidAsync(uuid, BluetoothCacheMode.Uncached).AsTask(cancellationToken);
        if (found.Status != GattCommunicationStatus.Success || found.Characteristics.Count == 0)
        {
            throw new IOException($"The ClipLink service lacks {uuid} ({found.Status}).");
        }
        return found.Characteristics[0];
    }

    private void OnValueChanged(GattCharacteristic sender, GattValueChangedEventArgs args)
    {
        byte[] packet = args.CharacteristicValue.ToArray();
        PacketReceived?.Invoke(packet);
    }

    private void OnConnectionStatusChanged(BluetoothLEDevice sender, object args)
    {
        if (sender.ConnectionStatus != BluetoothConnectionStatus.Disconnected) return;
        if (Interlocked.Exchange(ref dropped, 1) == 0) Dropped?.Invoke();
    }
}
