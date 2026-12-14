namespace ClipboardDaemon.Ble;

// One GATT connection as packets (docs/ble-wire.md, section 6): each write
// to Rx and each Tx notification is one segment. BleStream turns it into a
// byte stream.
public interface IBlePacketLink : IDisposable
{
    // V: the largest value one packet may hold now. Read again before each
    // packet, since it can change mid-stream.
    int ValueMax { get; }

    // How many packets BleStream may have started and not yet seen taken.
    // 1: each is awaited before the next. More is safe only within the
    // peer's reorder window (section 6), since the platform may finish them
    // in any order.
    int MaxInFlight => 1;

    // Writes one packet (write without response); returns once the platform
    // has taken it. With MaxInFlight over 1, called again before the last
    // call's task ended.
    Task WriteAsync(ReadOnlyMemory<byte> packet, CancellationToken cancellationToken);

    // Each notification, in order. The array is the handler's to keep.
    event Action<byte[]>? PacketReceived;

    // The connection went away without a CLOSE.
    event Action? Dropped;

    // Ident succeeded: the link is worth keeping (Windows: MaintainConnection).
    void Identified();
}
