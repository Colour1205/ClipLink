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
    // See IBlePacketLink.MaxInFlight.
    public int MaxInFlight { get; set; } = 1;
    // While set, a write is not taken until a test calls Take(i) (or Fail(i))
    // for its index in Written; it reaches the other end then, so packets can
    // arrive in another order than written.
    public volatile bool Holding;
    private readonly Dictionary<int, TaskCompletionSource> held = new();
    private int inFlight;
    public int MostInFlight { get; private set; }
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
        if (!Holding)
        {
            lock (gate) written.Add(copy);
            Deliver(copy);
            return Task.CompletedTask;
        }
        var taken = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        lock (gate)
        {
            held[written.Count] = taken;
            written.Add(copy);
            inFlight++;
            MostInFlight = Math.Max(MostInFlight, inFlight);
        }
        return taken.Task;
    }

    // The held write at index of Written is taken (reaches the other end).
    public void Take(int index)
    {
        TaskCompletionSource taken;
        byte[] packet;
        lock (gate)
        {
            taken = held[index];
            held.Remove(index);
            packet = written[index];
            inFlight--;
        }
        Deliver(packet);
        taken.SetResult();
    }

    // The held write at index of Written fails, as a refused notification.
    public void Fail(int index)
    {
        TaskCompletionSource taken;
        lock (gate)
        {
            taken = held[index];
            held.Remove(index);
            inFlight--;
        }
        taken.SetException(new IOException("refused"));
    }

    // Indexes of the writes still held.
    public List<int> Held
    {
        get { lock (gate) return held.Keys.Order().ToList(); }
    }

    private void Deliver(byte[] packet)
    {
        if (!Muted && Loses?.Invoke(packet) != true) other?.Receive(packet);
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
