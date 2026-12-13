using System.Diagnostics;

namespace ClipboardDaemon.Networking;

// Which queue a line waits in on a BLE link. Live: new entries, deletes,
// unpair, key envelopes and the small sync messages. History: answers to
// history requests, which can be many and big.
public enum OutboxLane { Live, History }

// The outbox of a BLE link (design section 5): two lanes, one line in flight.
// The live lane always goes first, so fresh text waits at most for the line
// already being written, never behind a backlog of history. Each line's write
// time feeds rate, which sets the link's picture cap. Lines are written by
// write, one at a time, in lane order and in the order queued within a lane.
public sealed class LinkOutbox
{
    private readonly Func<ReadOnlyMemory<byte>, Task> write;
    private readonly LinkRate? rate;
    private readonly object gate = new();
    private readonly Queue<Item> live = new();
    private readonly Queue<Item> history = new();
    private bool writing;
    private Exception? closed;

    private sealed record Item(ReadOnlyMemory<byte> Line, TaskCompletionSource Done);

    public LinkOutbox(Func<ReadOnlyMemory<byte>, Task> write, LinkRate? rate = null)
    {
        this.write = write;
        this.rate = rate;
    }

    // Whether a line is being written now: a heartbeat skips its ping then.
    public bool Busy
    {
        get { lock (gate) return writing; }
    }

    // Queues line (which must not change until the task ends); the task ends
    // once it is written, or fails with what the write threw, or when Close
    // came first.
    public Task Enqueue(ReadOnlyMemory<byte> line, OutboxLane lane)
    {
        var item = new Item(line, new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously));
        lock (gate)
        {
            if (closed != null) return Task.FromException(closed);
            (lane == OutboxLane.Live ? live : history).Enqueue(item);
            if (writing) return item.Done.Task;
            writing = true;
        }
        _ = Task.Run(Pump);
        return item.Done.Task;
    }

    // Fails every line still waiting; a line being written finishes or fails
    // on its own.
    public void Close()
    {
        List<Item> dropped;
        lock (gate)
        {
            closed ??= new ObjectDisposedException(nameof(LinkOutbox), "the link closed");
            dropped = live.Concat(history).ToList();
            live.Clear();
            history.Clear();
        }
        foreach (var item in dropped) item.Done.TrySetException(closed);
    }

    private async Task Pump()
    {
        while (Next() is { } item)
        {
            try
            {
                long started = Stopwatch.GetTimestamp();
                await write(item.Line);
                rate?.Record(item.Line.Length, Stopwatch.GetElapsedTime(started));
                item.Done.TrySetResult();
            }
            catch (Exception ex)
            {
                item.Done.TrySetException(ex);
            }
        }
    }

    private Item? Next()
    {
        lock (gate)
        {
            if (live.TryDequeue(out var item) || history.TryDequeue(out item)) return item;
            writing = false;
            return null;
        }
    }
}
