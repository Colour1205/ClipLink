namespace ClipboardDaemon.Ble;

// One GATT connection as packets (docs/ble-wire.md, section 6): each write
// to Rx and each Tx notification is one segment. BleStream turns it into a
// byte stream.
public interface IBlePacketLink : IDisposable
{
    // V: the largest value one packet may hold now. Read again before each
    // packet, since it can change mid-stream.
    int ValueMax { get; }

    // Writes one packet (write without response); returns once the platform
    // has taken it.
    Task WriteAsync(ReadOnlyMemory<byte> packet, CancellationToken cancellationToken);

    // Each notification, in order. The array is the handler's to keep.
    event Action<byte[]>? PacketReceived;

    // The connection went away without a CLOSE.
    event Action? Dropped;

    // Ident succeeded: the link is worth keeping (Windows: MaintainConnection).
    void Identified();
}
