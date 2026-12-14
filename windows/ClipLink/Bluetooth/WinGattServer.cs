using System.Runtime.InteropServices.WindowsRuntime;
using ClipboardDaemon.Ble;
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.GenericAttributeProfile;

namespace ClipLink.Bluetooth;

// This PC as a BLE peripheral (IBlePeripheral, docs/ble-v2-plan.md section 2):
// the ClipLink GATT service (Rx write with or without response, Tx notify,
// both open) advertised connectable through GattServiceProvider, so phones that
// can't advertise find this PC and dial it. Each GattSession is one central
// with a WinServerLink of its own (ServerSessions).
//
// The advert carries the engine's token as the service's ServiceData (AD
// 0x21, docs/ble-wire.md section 2). Without it Windows puts every published
// GATT service's UUID in the packet, which overflows and never goes on air.
// With it the advert is on air even while the status reads Aborted, so
// Aborted counts as on air (AdvertPlan); only a start that throws is a
// failure. Advertise runs every engine tick, so an advert the platform
// stopped starts again within a second, and a new token restarts it; a
// provider whose start keeps throwing is let go of and made again. Since
// Aborted can't be told from a lost advert, radio on and resume restart it
// (AdvertResets), and AdvertPlan restarts an Aborted one with no central
// every minute.
internal sealed class WinGattServer : IBlePeripheral, IDisposable
{
    private static readonly TimeSpan AdapterRecheck = TimeSpan.FromSeconds(30);
    // Throwing starts in a row before the provider is made again.
    private const int FailuresBeforeRemake = 3;

    private sealed record Server(GattServiceProvider Provider, GattLocalCharacteristic Rx, GattLocalCharacteristic Tx)
    {
        public AdvertPlan Plan { get; } = new();
    }

    // Whether the advert asks to be discoverable: true, as in the field test
    // that worked; debug builds can try false (--advert-discoverable false).
    private readonly bool discoverable;
    private readonly object gate = new();
    private readonly BleTrace trace = new();
    private readonly ServerSessions sessions = new();
    private readonly AdvertResets resets = new();
    private Server? server;
    private bool creating;
    private byte[]? wanted;
    private int failures;
    // No provider is made before this (an adapter that can't, or a failed try).
    private DateTime? createAfter;
    private volatile bool supported = true;

    public WinGattServer(bool discoverable = true)
    {
        this.discoverable = discoverable;
        resets.Reset += OnAdvertReset;
    }

    public bool Supported => supported;

    public bool HasCentral => sessions.Links().Count > 0;

    public event Action<IBleServerLink>? CentralArrived;

    public void Advertise(byte[]? token)
    {
        Server? ready;
        lock (gate)
        {
            wanted = token;
            ready = server;
            if (token != null && ready == null && !creating && (createAfter is not { } after || DateTime.UtcNow >= after))
            {
                creating = true;
                _ = Task.Run(CreateAsync);
            }
        }
        if (ready != null) Apply(ready, token);
    }

    public void Dispose()
    {
        Server? old;
        lock (gate)
        {
            wanted = null;
            old = server;
            server = null;
        }
        resets.Reset -= OnAdvertReset;
        resets.Dispose();
        if (old != null) Release(old);
        foreach (var link in sessions.Links()) link.Drop();
    }

    private void Apply(Server ready, byte[]? token)
    {
        bool failed = false;
        lock (ready.Plan)
        {
            try
            {
                var status = ready.Provider.AdvertisementStatus;
                switch (ready.Plan.Next(token, StateOf(status), HasCentral))
                {
                    case AdvertStep.Start:
                        Start(ready, token!, status);
                        break;
                    case AdvertStep.Restart:
                        ready.Provider.StopAdvertising();
                        ready.Plan.Stopped();
                        Start(ready, token!, status);
                        break;
                    case AdvertStep.Stop:
                        ready.Provider.StopAdvertising();
                        ready.Plan.Stopped();
                        break;
                }
            }
            catch (Exception ex)
            {
                failed = true;
                trace.Changed("start", $"advert can't start: {ex.GetType().Name}: {ex.Message}");
            }
        }
        if (KeepsFailing(ready, failed)) Remake(ready);
    }

    private void Start(Server ready, byte[] token, GattServiceProviderAdvertisementStatus was)
    {
        ready.Provider.StartAdvertising(new GattServiceProviderAdvertisingParameters
        {
            IsConnectable = true,
            IsDiscoverable = discoverable,
            ServiceData = token.AsBuffer(),
        });
        ready.Plan.Started(token);
        trace.Changed("start", $"advert starting (was {was}, discoverable={discoverable})");
    }

    // Aborted and StartedWithoutAllAdvertisementData are on air: with service
    // data set Windows reports them for an advert that works. Aborted is also
    // what a lost advert reads, so it is only Unconfirmed.
    private static AdvertState StateOf(GattServiceProviderAdvertisementStatus status) => status switch
    {
        GattServiceProviderAdvertisementStatus.Created => AdvertState.Idle,
        GattServiceProviderAdvertisementStatus.Started
            or GattServiceProviderAdvertisementStatus.StartedWithoutAllAdvertisementData => AdvertState.Running,
        GattServiceProviderAdvertisementStatus.Aborted => AdvertState.Unconfirmed,
        _ => AdvertState.Stopped,
    };

    // The next tick restarts the advert.
    private void OnAdvertReset(string why)
    {
        Server? ready;
        lock (gate) ready = server;
        if (ready == null) return;
        lock (ready.Plan) ready.Plan.Stopped();
        trace.Changed("reset", $"advert restarts after {why}");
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
        trace.Changed("create", $"the advert failed to start {FailuresBeforeRemake} times - making the GATT server again");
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
            if (!OperatingSystem.IsWindowsVersionAtLeast(10, 0, 18362))
            {
                supported = false;
                trace.Changed("create", "this Windows can't put service data in a GATT advert - not advertising");
                return;
            }
            var adapter = await BluetoothAdapter.GetDefaultAsync();
            if (adapter == null || !adapter.IsPeripheralRoleSupported)
            {
                supported = false;
                trace.Changed("create", adapter == null ? "no Bluetooth adapter - not advertising" : "this adapter can't be a peripheral - not advertising");
                return;
            }
            supported = true;
            resets.Watch(await adapter.GetRadioAsync());
            made = await MakeServer();
        }
        catch (Exception ex)
        {
            trace.Changed("create", $"GATT server not made: {ex.GetType().Name}: {ex.Message}");
        }
        finally
        {
            byte[]? token;
            lock (gate)
            {
                creating = false;
                failures = 0;
                if (made != null) server = made;
                createAfter = made == null ? DateTime.UtcNow + AdapterRecheck : null;
                token = wanted;
            }
            if (made != null) Apply(made, token);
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
            CharacteristicProperties = GattCharacteristicProperties.Write | GattCharacteristicProperties.WriteWithoutResponse,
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

    // Writes go to the link in the order they come, numbered before the
    // await: their requests can finish in any order, and a burst of them
    // can finish further apart than the reorder window (ArrivalOrder).
    // A write with response is answered once its value is taken, also for a
    // session this side ignores, so its central never waits on it
    // (docs/ble-wire.md, section 7).
    private async void OnWriteRequested(GattLocalCharacteristic sender, GattWriteRequestedEventArgs args)
    {
        using var deferral = args.GetDeferral();
        WinServerLink? link = null;
        long ticket = 0;
        byte[]? packet = null;
        GattWriteRequest? request = null;
        try
        {
            link = LinkFor(args.Session);
            if (link != null) ticket = link.Arrive();
        }
        catch (Exception ex)
        {
            // Still read and answered below, so its central isn't left waiting.
            link = null;
            trace.Changed("write", $"an Rx write found no link: {ex.GetType().Name}: {ex.Message}");
        }
        try
        {
            request = await args.GetRequestAsync();
            if (request == null) return;
            packet = request.Value.ToArray();
        }
        catch (Exception ex)
        {
            trace.Changed("write", $"an Rx write failed: {ex.GetType().Name}: {ex.Message}");
        }
        finally
        {
            Answer(request, taken: packet != null);
            DeliverArrived(link, ticket, packet);
        }
    }

    // Answers a write with response: success once its value was taken, else
    // an error, so the central sends that packet again. Nothing to answer for
    // a write without response.
    private void Answer(GattWriteRequest? request, bool taken)
    {
        if (request == null || request.Option != GattWriteOption.WriteWithResponse) return;
        try
        {
            if (taken) request.Respond();
            else request.RespondWithProtocolError(GattProtocolError.UnlikelyError);
        }
        catch (Exception ex)
        {
            trace.Changed("write", $"an Rx write couldn't be answered: {ex.GetType().Name}: {ex.Message}");
        }
    }

    // Hands the write on in arrival order. Caught here: this runs at the end
    // of an async void handler, where a throw would end the process.
    private void DeliverArrived(WinServerLink? link, long ticket, byte[]? packet)
    {
        try
        {
            link?.Arrived(ticket, packet);
        }
        catch (Exception ex)
        {
            trace.Changed("write", $"an Rx write couldn't be delivered: {ex.GetType().Name}: {ex.Message}");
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
