namespace ClipboardDaemon.Ble;

// The bytes a BleStream has received in order and not read yet. One reader
// at a time; Add and Complete from any thread.
internal sealed class BleReadQueue
{
    private readonly object gate = new();
    private readonly Queue<ReadOnlyMemory<byte>> chunks = new();
    private int headOffset; // bytes of the first chunk already read
    private long unread;
    private bool completed;
    private TaskCompletionSource? waiter;

    public long Unread
    {
        get { lock (gate) return unread; }
    }

    public void Add(ReadOnlyMemory<byte> chunk)
    {
        if (chunk.IsEmpty) return;
        TaskCompletionSource? wake;
        lock (gate)
        {
            if (completed) return;
            chunks.Enqueue(chunk);
            unread += chunk.Length;
            wake = waiter;
            waiter = null;
        }
        wake?.TrySetResult();
    }

    // No more bytes come: a reader gets what is left, then 0.
    public void Complete()
    {
        TaskCompletionSource? wake;
        lock (gate)
        {
            completed = true;
            wake = waiter;
            waiter = null;
        }
        wake?.TrySetResult();
    }

    public async ValueTask<int> ReadAsync(Memory<byte> destination, CancellationToken cancellationToken)
    {
        if (destination.IsEmpty) return 0;
        while (true)
        {
            Task wait;
            lock (gate)
            {
                if (chunks.Count > 0) return Take(destination.Span);
                if (completed) return 0;
                waiter ??= new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                wait = waiter.Task;
            }
            await wait.WaitAsync(cancellationToken);
        }
    }

    // Under gate.
    private int Take(Span<byte> destination)
    {
        int taken = 0;
        while (taken < destination.Length && chunks.Count > 0)
        {
            var chunk = chunks.Peek()[headOffset..];
            int count = Math.Min(chunk.Length, destination.Length - taken);
            chunk.Span[..count].CopyTo(destination[taken..]);
            taken += count;
            if (count < chunk.Length)
            {
                headOffset += count; // the rest of it is read next
            }
            else
            {
                chunks.Dequeue();
                headOffset = 0;
            }
        }
        unread -= taken;
        return taken;
    }
}
