using System.Runtime.InteropServices.WindowsRuntime;
using ClipboardDaemon.Ble;
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.GenericAttributeProfile;

namespace ClipLink.Bluetooth;

// This PC as a BLE peripheral (IBlePeripheral, docs/ble-v2-plan.md section 2):
// the ClipLink GATT service (Rx write without response, Tx notify, both
// open) advertised connectable through GattServiceProvider, so phones that
// can't advertise find this PC and dial it. Each GattSession is one central
// with a WinServerLink of its own (ServerSessions). Advertise(true) runs every
// engine tick, so an advert the platform stopped (Aborted,
// the radio off and on again, sleep) starts again within a second; a provider
// that keeps failing is let go of and made again.
internal sealed class WinGattServer : IBlePeripheral, IDisposable
{
    private static readonly TimeSpan AdapterRecheck = TimeSpan.FromSeconds(30);
    // Ticks in a row the advert fails before the provider is made again.
    private const int FailuresBeforeRemake = 3;

    private sealed record Server(GattServiceProvider Provider, GattLocalCharacteristic Rx, GattLocalCharacteristic Tx);

    // Whether the advert asks to be discoverable: true, as in the field test
    // that worked (it keeps the service UUID on air); debug builds can try
    // false (--advert-discoverable false).
    private readonly bool discoverable;
    private readonly object gate = new();
    private readonly BleTrace trace = new();
    private readonly ServerSessions sessions = new();
    private Server? server;
    private bool creating;
    private bool wanted;
    private int failures;
    // No provider is made before this (an adapter that can't, or a failed try).
    private DateTime? createAfter;
    private volatile bool supported = true;

    public WinGattServer(bool discoverable = true) => this.discoverable = discoverable;

    public bool Supported => supported;

    public event Action<IBleServerLink>? CentralArrived;

    public void Advertise(bool on)
    {
        Server? ready;
        lock (gate)
        {
            wanted = on;
            ready = server;
            if (on && ready == null && !creating && (createAfter is not { } after || DateTime.UtcNow >= after))
            {
                creating = true;
                _ = Task.Run(CreateAsync);
            }
        }
        if (ready != null) Apply(ready, on);
    }

    public void Dispose()
    {
        Server? old;
        lock (gate)
        {
            wanted = false;
            old = server;
            server = null;
        }
        if (old != null) Release(old);
        foreach (var link in sessions.Links()) link.Drop();
    }

    private void Apply(Server ready, bool on)
    {
        bool failed;
        try
        {
            var status = ready.Provider.AdvertisementStatus;
            bool running = status == GattServiceProviderAdvertisementStatus.Started
                || (OperatingSystem.IsWindowsVersionAtLeast(10, 0, 18362) && status == GattServiceProviderAdvertisementStatus.StartedWithoutAllAdvertisementData);
            failed = on && status == GattServiceProviderAdvertisementStatus.Aborted;
            if (on && !running)
            {
                ready.Provider.StartAdvertising(new GattServiceProviderAdvertisingParameters { IsConnectable = true, IsDiscoverable = discoverable });
                trace.Changed("start", $"advert starting (was {status}, discoverable={discoverable})");
            }
            else if (!on && status != GattServiceProviderAdvertisementStatus.Stopped && status != GattServiceProviderAdvertisementStatus.Created)
            {
                ready.Provider.StopAdvertising();
            }
        }
        catch (Exception ex)
        {
            failed = true;
            trace.Changed("start", $"advert can't start: {ex.GetType().Name}: {ex.Message}");
        }
        if (KeepsFailing(ready, failed)) Remake(ready);
    }

    // Counts the ticks in a row ready failed; true when it is to be let go of.
    private bool KeepsFailing(Server ready, bool failed)
    {
        lock (gate)
        {
            if (server != ready) return false;
            failures = failed ? failures + 1 : 0;
            if (failures < FailuresBeforeRemake) return false;
            failures = 0;
            server = null; // the next tick makes another
            return true;
        }
    }

    private void Remake(Server old)
    {
        trace.Changed("create", $"the advert failed {FailuresBeforeRemake} times - making the GATT server again");
        Release(old);
        foreach (var link in sessions.Links()) link.Drop(); // on the old service
    }

    private void Release(Server old)
    {
        old.Rx.WriteRequested -= OnWriteRequested;
        old.Tx.SubscribedClientsChanged -= OnSubscribersChanged;
        old.Provider.AdvertisementStatusChanged -= OnAdvertStatusChanged;
        try
        {
            old.Provider.StopAdvertising();
        }
        catch (Exception)
        {
            // already unusable
        }
    }

    private async Task CreateAsync()
    {
        Server? made = null;
        try
        {
            var adapter = await BluetoothAdapter.GetDefaultAsync();
            if (adapter == null || !adapter.IsPeripheralRoleSupported)
            {
                supported = false;
                trace.Changed("create", adapter == null ? "no Bluetooth adapter - not advertising" : "this adapter can't be a peripheral - not advertising");
                return;
            }
            supported = true;
            made = await MakeServer();
        }
        catch (Exception ex)
        {
            trace.Changed("create", $"GATT server not made: {ex.GetType().Name}: {ex.Message}");
        }
        finally
        {
            bool on;
            lock (gate)
            {
                creating = false;
                failures = 0;
                if (made != null) server = made;
                createAfter = made == null ? DateTime.UtcNow + AdapterRecheck : null;
                on = wanted;
            }
            if (made != null) Apply(made, on);
        }
    }

    private async Task<Server?> MakeServer()
    {
        var created = await GattServiceProvider.CreateAsync(BleUuids.Service);
        if (created.Error != BluetoothError.Success)
        {
            trace.Changed("create", $"GATT service not made: {created.Error}");
            return null;
        }
        var made = created.ServiceProvider;
        var rx = await made.Service.CreateCharacteristicAsync(BleUuids.Rx, new GattLocalCharacteristicParameters
        {
            CharacteristicProperties = GattCharacteristicProperties.WriteWithoutResponse,
            WriteProtectionLevel = GattProtectionLevel.Plain,
        });
        var notify = await made.Service.CreateCharacteristicAsync(BleUuids.Tx, new GattLocalCharacteristicParameters
        {
            CharacteristicProperties = GattCharacteristicProperties.Notify,
            ReadProtectionLevel = GattProtectionLevel.Plain,
        });
        if (rx.Error != BluetoothError.Success || notify.Error != BluetoothError.Success)
        {
            trace.Changed("create", $"GATT characteristics not made: rx={rx.Error} tx={notify.Error}");
            if ((object)made is IDisposable halfMade) halfMade.Dispose();
            return null;
        }
        var ready = new Server(made, rx.Characteristic, notify.Characteristic);
        ready.Rx.WriteRequested += OnWriteRequested;
        ready.Tx.SubscribedClientsChanged += OnSubscribersChanged;
        made.AdvertisementStatusChanged += OnAdvertStatusChanged;
        trace.Changed("create", "GATT server ready");
        return ready;
    }

    private void OnAdvertStatusChanged(GattServiceProvider sender, GattServiceProviderAdvertisementStatusChangedEventArgs args) =>
        trace.Changed("status", $"advert {args.Status}{(args.Error != BluetoothError.Success ? $" ({args.Error})" : "")}");

    // Writes are taken in the order they come; one whose request completes
    // late is put back in place by the segment sequence (ReorderBuffer).
    private async void OnWriteRequested(GattLocalCharacteristic sender, GattWriteRequestedEventArgs args)
    {
        using var deferral = args.GetDeferral();
        try
        {
            var link = LinkFor(args.Session);
            var request = await args.GetRequestAsync();
            if (request == null || link == null) return;
            if (request.Option == GattWriteOption.WriteWithResponse) request.Respond();
            link.Receive(request.Value.ToArray());
        }
        catch (Exception ex)
        {
            trace.Changed("write", $"an Rx write failed: {ex.GetType().Name}: {ex.Message}");
        }
    }

    private void OnSubscribersChanged(GattLocalCharacteristic sender, object args)
    {
        try
        {
            var clients = sender.SubscribedClients.ToList();
            var now = clients.Select(client => client.Session.DeviceId.Id).ToHashSet();
            foreach (var client in clients) LinkFor(client.Session)?.OnSubscribed(client);
            foreach (var link in sessions.Links().Where(link => link.Subscribed.IsCompletedSuccessfully && !now.Contains(link.Session.DeviceId.Id)))
            {
                link.Drop(); // unsubscribed
            }
        }
        catch (Exception ex)
        {
            trace.Changed("subscribers", $"subscriber change failed: {ex.GetType().Name}: {ex.Message}");
        }
    }

    // The session's link, made (and the engine told) at its first event;
    // null for a session this side let go of, or with no service.
    private WinServerLink? LinkFor(GattSession session)
    {
        GattLocalCharacteristic? tx;
        lock (gate) tx = server?.Tx;
        if (tx == null) return null;
        var (link, made, stale) = sessions.LinkFor(session, () => new WinServerLink(session, tx, sessions.Ended));
        stale?.Drop();
        if (link == null || !made) return link;
        if (sessions.Watch(session))
        {
            session.SessionStatusChanged += OnSessionStatusChanged;
            session.MaxPduSizeChanged += OnMaxPduSizeChanged;
        }
        BleTrace.Line($"central arrived mtu={SafeMaxPdu(session)}");
        CentralArrived?.Invoke(link);
        return link;
    }

    private void OnSessionStatusChanged(GattSession session, GattSessionStatusChangedEventArgs args)
    {
        if (args.Status != GattSessionStatus.Closed) return;
        session.SessionStatusChanged -= OnSessionStatusChanged;
        session.MaxPduSizeChanged -= OnMaxPduSizeChanged;
        sessions.Closed(session)?.Drop();
    }

    private void OnMaxPduSizeChanged(GattSession session, object args) =>
        BleTrace.Line($"mtu={SafeMaxPdu(session)}");

    private static int SafeMaxPdu(GattSession session)
    {
        try
        {
            return session.MaxPduSize;
        }
        catch (Exception)
        {
            return 0;
        }
    }
}
