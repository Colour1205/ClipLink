using ClipboardDaemon.Ble;

namespace ClipLink.Tests;

// Two ends of an in-memory GATT connection: what one writes, the other gets
// as a packet, in order. Every packet written is kept, for tests to look at.
// Disposing one end drops the other. Also linked into ClipLink.EngineTests.
internal sealed class MemoryPacketLink : IBlePacketLink
{
    private readonly object gate = new();
    private readonly List<byte[]> written = new();
    private MemoryPacketLink? other;
    private bool disposed;

    public int ValueMax { get; set; } = 20;
    // While set, what this end writes is kept but never reaches the other.
    public volatile bool Muted;
    // Packets this says yes to are kept but lost on the way, as a radio may.
    public Func<byte[], bool>? Loses;
    public bool IsIdentified { get; private set; }
    public bool IsDisposed => disposed;

    public event Action<byte[]>? PacketReceived;
    public event Action? Dropped;

    public static (MemoryPacketLink Central, MemoryPacketLink Peripheral) Pair()
    {
        var central = new MemoryPacketLink();
        var peripheral = new MemoryPacketLink();
        central.other = peripheral;
        peripheral.other = central;
        return (central, peripheral);
    }

    public List<byte[]> Written
    {
        get { lock (gate) return written.ToList(); }
    }

    public Task WriteAsync(ReadOnlyMemory<byte> packet, CancellationToken cancellationToken)
    {
        if (disposed) throw new IOException("disposed");
        byte[] copy = packet.ToArray();
        lock (gate) written.Add(copy);
        if (!Muted && Loses?.Invoke(copy) != true) other?.Receive(copy);
        return Task.CompletedTask;
    }

    // A packet straight from the other end, as a test makes it.
    public void Receive(byte[] packet)
    {
        if (!disposed) PacketReceived?.Invoke(packet);
    }

    public void Identified() => IsIdentified = true;

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        if (other is { disposed: false } peer) peer.Dropped?.Invoke();
    }
}
