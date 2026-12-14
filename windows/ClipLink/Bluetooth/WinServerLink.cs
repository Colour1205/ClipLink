using System.Runtime.InteropServices.WindowsRuntime;
using ClipboardDaemon.Ble;
using Windows.Devices.Bluetooth.GenericAttributeProfile;

namespace ClipLink.Bluetooth;

// One central connected to WinGattServer (one GattSession), as packets
// (IBleServerLink): its Rx writes in, notifications to that central alone out
// (docs/ble-wire.md, section 7). Nothing is sent before it subscribed to Tx.
// Packets that come before the engine attaches are held for it. ValueMax is
// the client's MaxNotificationSize, read again before each packet; up to
// MaxInFlight notifications are in flight at once. Dispose
// lets go: WinGattServer then ignores the session until it closes, since
// Windows can't disconnect a central.
internal sealed class WinServerLink : IBleServerLink
{
    private const int DefaultValueMax = 20;
    // Read once per run (see NotifyWindow).
    private static readonly int NotifyInFlight = NotifyWindow.From(Environment.GetEnvironmentVariable(NotifyWindow.Variable));

    private readonly GattLocalCharacteristic tx;
    // Told when the link ends: whether the session went too.
    private readonly Action<WinServerLink, bool> onEnded;
    private readonly TaskCompletionSource subscribed = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly object gate = new();
    private readonly ArrivalOrder arrivals;
    private List<byte[]>? held = new();
    private Action<byte[]>? received;
    private volatile GattSubscribedClient? client;
    private int ended;

    public WinServerLink(GattSession session, GattLocalCharacteristic tx, Action<WinServerLink, bool> onEnded)
    {
        Session = session;
        this.tx = tx;
        this.onEnded = onEnded;
        arrivals = new ArrivalOrder(Receive);
    }

    public GattSession Session { get; }

    public bool HasEnded => Volatile.Read(ref ended) == 1;

    public Task Subscribed => subscribed.Task;

    public event Action<byte[]>? PacketReceived
    {
        add
        {
            lock (gate)
            {
                received += value;
                if (held is { } waiting && value != null)
                {
                    held = null;
                    foreach (byte[] packet in waiting) value(packet);
                }
            }
        }
        remove
        {
            lock (gate) received -= value;
        }
    }

    public event Action? Dropped;

    public int ValueMax
    {
        get
        {
            try
            {
                return client is { } subscriber ? Math.Max(DefaultValueMax, (int)subscriber.MaxNotificationSize) : DefaultValueMax;
            }
            catch (Exception)
            {
                return DefaultValueMax;
            }
        }
    }

    // Notifications are started back to back, up to NotifyWindow (see
    // BleStream.WriteAsync).
    public int MaxInFlight => NotifyInFlight;

    // An Rx write has come: its number in arrival order, taken before its
    // request is read.
    public long Arrive() => arrivals.Take();

    // The write numbered ticket was read (null: it failed). Writes go on in
    // the order they came, whatever order their reads finish in.
    public void Arrived(long ticket, byte[]? packet) => arrivals.Done(ticket, packet);

    private void Receive(byte[] packet)
    {
        if (HasEnded) return;
        lock (gate)
        {
            if (received == null) held?.Add(packet);
            else received(packet);
        }
    }

    public void OnSubscribed(GattSubscribedClient subscriber)
    {
        client = subscriber;
        if (subscribed.TrySetResult()) Console.WriteLine($"[ble] central subscribed mtu={SafeMaxPdu()} notify={ValueMax} window={NotifyInFlight}");
    }

    // The session closed, or the central unsubscribed.
    public void Drop()
    {
        if (Interlocked.Exchange(ref ended, 1) == 1) return;
        subscribed.TrySetCanceled();
        Dropped?.Invoke();
        onEnded(this, true);
    }

    public async Task WriteAsync(ReadOnlyMemory<byte> packet, CancellationToken cancellationToken)
    {
        if (HasEnded) throw new IOException("The central went away.");
        var subscriber = client ?? throw new IOException("The central hasn't subscribed.");
        var result = await tx.NotifyValueAsync(packet.ToArray().AsBuffer(), subscriber).AsTask(cancellationToken);
        if (result.Status != GattCommunicationStatus.Success)
        {
            throw new IOException($"A Bluetooth notification failed ({result.Status}).");
        }
    }

    // Nothing to keep: the central holds the connection.
    public void Identified() { }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref ended, 1) == 1) return;
        subscribed.TrySetCanceled();
        onEnded(this, false);
    }

    private int SafeMaxPdu()
    {
        try
        {
            return Session.MaxPduSize;
        }
        catch (Exception)
        {
            return 0;
        }
    }
}
