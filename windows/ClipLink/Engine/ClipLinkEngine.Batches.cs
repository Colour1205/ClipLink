using ClipboardDaemon.Storage;

namespace ClipboardDaemon.Engine;

// Live entries that arrive as one batch (several files or pictures picked on
// a phone and sent at once - see BatchTag) go on the clipboard together, in
// one write, once all of them and their bytes are here (see ReceivedBatches).
// One write per entry left only one item on the clipboard.
public sealed partial class ClipLinkEngine
{
    // How often open batches are looked at, while there are any: a batch can
    // become ready by time alone (no new member for BatchQuiet).
    private static readonly TimeSpan BatchCheckInterval = TimeSpan.FromMilliseconds(250);

    // Made by Start, with EngineOptions.BatchQuiet.
    private ReceivedBatches receivedBatches = null!;
    private readonly object batchTimerGate = new();
    private Timer? batchTimer;
    // Set by StopBatchChecks, under batchTimerGate: no timer is made after.
    private bool batchChecksStopped;

    // A live entry (in history already) with a valid Batch: gathered instead
    // of applied. A file's bytes are still asked for at once, but nothing
    // waits on them per file (no PendingApply): the batch does.
    private void CollectBatchMember(ClipboardEntry entry)
    {
        if (entry.Type == "file")
        {
            if (ParseFileEntry(entry) is not { } payload) return;
            if (!fileStore.Exists(payload.FileHash)) SendFileRequest(payload.FileHash, connectionsByDeviceId.Values);
        }
        bool added;
        lock (batchTimerGate)
        {
            added = receivedBatches.Add(entry, Environment.TickCount64, clipboardSync.Mark);
            if (added && !batchChecksStopped) batchTimer ??= new Timer(_ => CheckBatches(), null, BatchCheckInterval, BatchCheckInterval);
        }
        if (!added)
        {
            Console.WriteLine($"[clip] {entry.Type} entry from {DeviceLabel.ShortId(entry.DeviceId)} came after its batch was done - stored, not applied");
            return;
        }
        CheckBatches();
    }

    // Applies (or only keeps) every batch that is done now. Called when a
    // member or a file's bytes arrive, an entry is deleted, and on the timer.
    private void CheckBatches()
    {
        if (stopping.IsCancellationRequested)
        {
            StopBatchChecks();
            return;
        }
        if (receivedBatches.IsEmpty) return;
        try
        {
            var done = receivedBatches.Decide(Environment.TickCount64, clipboardSync.ChangedSince, IsKept, HasBytes);
            foreach (var decision in done) FinishBatch(decision);
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[clip] couldn't check received batches: {ex.GetType().Name}: {ex.Message}");
        }
        lock (batchTimerGate)
        {
            if (!receivedBatches.IsEmpty) return;
            batchTimer?.Dispose();
            batchTimer = null;
        }
    }

    private void FinishBatch(ReceivedBatches.Decision decision)
    {
        var members = decision.Members;
        string from = members.Count > 0 ? DeviceLabel.ShortId(members[0].DeviceId) : "?";
        if (decision.Outcome == ReceivedBatches.Outcome.StoreOnly)
        {
            Console.WriteLine($"[clip] batch from {from}: something newer went on the clipboard, or every item was deleted - {members.Count} item(s) stored, not applied");
            return;
        }
        // Queued only if still nothing newer went on the clipboard - checked
        // with the queueing, so an item applied at this very moment wins.
        bool queued = members.Count == 1
            ? QueueReceived(members[0], unlessChangedSince: decision.Since)
            : clipboardSync.addGroupToQueue(members, fromElsewhere: members[0].DeviceId != ownId, decision.Since);
        Console.WriteLine(queued
            ? $"[clip] batch from {from}: {members.Count} item(s) onto the clipboard in one write"
            : $"[clip] batch from {from}: something newer went on the clipboard - {members.Count} item(s) stored, not applied");
    }

    private bool IsKept(ClipboardEntry entry) => !historyAccess.isEntryDeleted(entry) && historyAccess.isEntryInHistory(entry);

    private bool HasBytes(ClipboardEntry entry) =>
        entry.Type != "file" || (FilePayloadOf(entry) is { } payload && fileStore.Exists(payload.FileHash));

    // For good: once the engine is stopping no timer is made again.
    private void StopBatchChecks()
    {
        lock (batchTimerGate)
        {
            batchChecksStopped = true;
            batchTimer?.Dispose();
            batchTimer = null;
        }
    }
}
