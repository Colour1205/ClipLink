using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using ClipboardDaemon.Ble;
using ClipboardDaemon.Crypto;
using ClipboardDaemon.Networking;
using ClipboardDaemon.Storage;

namespace ClipboardDaemon.Engine;

// Peer connections and everything that travels over them: incoming
// messages, history batches and chunked file transfers.
public sealed partial class ClipLinkEngine
{
    // One message from a peer, as its UTF-8 bytes, on its connection's read
    // loop (see PeerConnection.MessageHandler). A file chunk of the usual
    // shape is read from the bytes as they are (FileChunk); anything else
    // becomes the string HandleMessage has always read. The bytes are only
    // good until this returns, and are read before anything is awaited.
    private async ValueTask HandleMessageUtf8(ReadOnlyMemory<byte> message, PeerConnection conn)
    {
        // One bad message is skipped, not fatal. An exception escaping
        // here used to end the whole connection with nothing logged (it
        // unwinds PeerConnection.Listen's read loop) - e.g. two peers'
        // history batches saving at once, or a malformed file message -
        // which looked like the connection randomly dropping.
        try
        {
            using var chunk = FileChunk.TryRead(message.Span);
            if (chunk != null)
            {
                if (IsParked(conn)) return; // no file streams on a standby
                await HandleFileChunk(chunk, conn);
                return;
            }
            await HandleMessage(Encoding.UTF8.GetString(message.Span), conn);
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[conn] error handling a message from {DeviceLabel.ShortId(conn.PeerDeviceId)} (connection kept): {ex.GetType().Name}: {ex.Message}");
        }
    }

    // Only a file chunk is awaited (see ReceiveChunkAsync); everything else
    // is done by the time this returns.
    private ValueTask HandleMessage(string msg, PeerConnection conn)
    {
        var envelope = JsonSerializer.Deserialize<Envelope>(msg);
        if (envelope == null)
        {
            Console.WriteLine("Received invalid message from peer."); // debug
            return default;
        }
        if (!ParkedTakes(envelope.Type) && IsParked(conn))
        {
            if (envelope.Type == "history_head") KeepParkedHead(envelope.Payload, conn);
            else BleTrace.Line($"dropped {envelope.Type} from {DeviceLabel.ShortId(conn.PeerDeviceId)}: standby");
            return default;
        }

        if (envelope.Type == "entry")
        {
            var entry = JsonSerializer.Deserialize<ClipboardEntry>(envelope.Payload);
            if (entry == null)
            {
                Console.WriteLine("Received invalid message from peer."); // debug
                return default;
            }
            if (!SigningService.Verify(entry, entry.DeviceId) || !trustStore.IsTrusted(entry.DeviceId))
            {
                Console.WriteLine($"Received {entry.Type} message with invalid signature from peer (verified={SigningService.Verify(entry, entry.DeviceId)}, trusted={trustStore.IsTrusted(entry.DeviceId)}).");
                return default;
            }
            if (historyAccess.isEntryDeleted(entry))
            {
                // deleted here earlier - neither back into history nor onto the clipboard
                Console.WriteLine($"[clip] received {entry.Type} entry from {DeviceLabel.ShortId(entry.DeviceId)} - deleted here, ignoring");
                return default;
            }
            // Into history first, and onto the clipboard only if history took
            // it: one already here, deleted meanwhile, or older than everything
            // a full history keeps (trimmed at once) is neither listed nor
            // applied - it used to overwrite the clipboard all the same.
            if (!historyAccess.addToHistory(entry))
            {
                Console.WriteLine($"[clip] received {entry.Type} entry from {DeviceLabel.ShortId(entry.DeviceId)} - already here, deleted, or older than all history keeps; ignoring");
                return default;
            }
            NotifyHistoryChanged();
            // The same entry may come over IP and the standby, and a big one
            // over IP after a newer small one (docs/ble-wire.md, section 10.5):
            // with "ble-standby" peers only, and never for a batch's entries.
            if (conn.Standby && entry.Batch == null && !senderOrder.ShouldApply(entry.DeviceId, entry.Timestamp))
            {
                Console.WriteLine($"[clip] received {entry.Type} entry from {DeviceLabel.ShortId(entry.DeviceId)} - older than one applied, history only");
                return default;
            }
            Console.WriteLine($"[clip] received {entry.Type} entry from {DeviceLabel.ShortId(entry.DeviceId)} - applying");
            ApplyReceivedEntry(entry, live: true);
        }
        else if (envelope.Type == "history_head")
        {
            HandleHistoryHead(envelope.Payload, conn);
        }
        else if (envelope.Type == "history_batch")
        {
            List<ClipboardEntry>? entries;
            try
            {
                entries = JsonSerializer.Deserialize<List<ClipboardEntry>>(envelope.Payload);
            }
            catch (Exception) when (conn.Protocol >= 2)
            {
                // Anything that makes the payload unreadable (not JSON, or no
                // payload at all) counts as an empty answer on version 2.
                entries = null;
            }
            if (entries == null)
            {
                Console.WriteLine("Received invalid message from peer."); // debug
                // On a version 2 connection a batch answers a request, which
                // must leave the queue: one nobody can read is an empty answer.
                if (conn.Protocol < 2) return default;
                entries = new List<ClipboardEntry>();
            }
            HandleHistoryBatch(entries, conn);
        }
        else if (envelope.Type == "history_request")
        {
            HandleHistoryRequest(envelope.Payload, conn);
        }
        else if (envelope.Type == "delete")
        {
            HandleDelete(envelope.Payload, conn);
        }
        else if (envelope.Type == "file_chunk")
        {
            return HandleFileChunk(envelope.Payload, conn);
        }
        else if (envelope.Type == "file_request")
        {
            HandleFileRequest(envelope.Payload, conn);
        }
        else if (envelope.Type == FileAckMessage.Type)
        {
            HandleFileAck(envelope.Payload, conn);
        }
        else if (envelope.Type == "unpair")
        {
            HandleUnpair(conn);
        }
        else if (envelope.Type == IpLostMessage.Type)
        {
            HandleIpLost(envelope.Payload, conn);
        }
        else if (!HandleBleKeyEnvelope(envelope, conn))
        {
            Console.WriteLine("Received message with unknown type from peer.");
        }
        return default;
    }

    // A peer's history_head. From a version 2 peer (see HandleSyncHead) it is
    // the keys and times of its history and its deletions. From a version 1 one
    // it is the newest entry of the history_batch that follows, and the keys of
    // all its entries (small, while the batch can be many MB). The newest entry is
    // checked like a live "entry" and added at once, with what a received item
    // does besides, so the Synced page shows it (as the front of a stack, when
    // the keys promise two or more new entries) while the batch is still
    // arriving. A head that does not check out is ignored, and the batch then
    // works as it always did.
    private void HandleHistoryHead(string payload, PeerConnection conn)
    {
        if (conn.Protocol >= 2)
        {
            HandleSyncHead(payload, conn);
            return;
        }
        var head = JsonSerializer.Deserialize<HistoryHead.Payload>(payload);
        if (!HistoryHead.Accept(head, entry => SigningService.Verify(entry, entry.DeviceId) && trustStore.IsTrusted(entry.DeviceId)))
        {
            Console.WriteLine("Received invalid history head from peer, ignoring it.");
            return;
        }
        var newest = head!.Newest;
        var result = historyAccess.AddHead(conn, head);
        if (result.Changed)
        {
            NotifyHistoryChanged();
        }
        if (result.Added != null)
        {
            Console.WriteLine($"[clip] history head from {DeviceLabel.ShortId(conn.PeerDeviceId)}: newest {newest.Type} entry added, {head.Keys.Count} in the batch to come");
            ApplyReceivedEntry(result.Added);
        }
    }

    // A peer's history_batch as ONE unit: every entry is checked as before
    // (signature, trusted maker, not deleted here), then all the new ones go
    // into history in one step, with one write to disk and one "history
    // changed" - not one of each per entry, which showed the Synced page's
    // cards arriving one at a time. What a received item does besides
    // (onto the clipboard, asking for a file's bytes) happens once for the
    // batch's newest new item, not once for every item - and only when that
    // is newer than everything this PC had (see BatchGroups.ApplyBatch):
    // otherwise the batch is stored quietly.
    // From a version 2 peer, a batch answers a history_request (see
    // HandleSyncAnswer, or HandleLateAnswer when the request had expired); one
    // nobody asked for is handled like a version 1 batch.
    private void HandleHistoryBatch(List<ClipboardEntry> entries, PeerConnection conn)
    {
        if (conn.Protocol >= 2 && syncRequests.Answered(conn, Environment.TickCount64, out int open) is { } request)
        {
            try
            {
                if (request.Expired) HandleLateAnswer(entries, conn);
                else HandleSyncAnswer(entries, conn, request, last: open == 0);
            }
            finally
            {
                syncRequests.Done(conn, request);
            }
            return;
        }
        var outcome = HistoryBatch.Apply(entries,
            isAcceptable: entry =>
            {
                if (SigningService.Verify(entry, entry.DeviceId) && trustStore.IsTrusted(entry.DeviceId)) return true;
                Console.WriteLine("Received message with invalid signature from peer.");
                return false;
            },
            isDeleted: historyAccess.isEntryDeleted,
            add: batch => historyAccess.AddBatch(batch, conn),
            changed: NotifyHistoryChanged);
        if (outcome.Added.Count == 0) return;
        Console.WriteLine($"[clip] history batch: {outcome.Added.Count} new, {outcome.Duplicates} known, {outcome.Deleted} deleted here, {outcome.Rejected} rejected");

        foreach (var entry in outcome.Added)
        {
            // (After a history_head the newest entry is already on the
            // clipboard, and this batch's newest is older: not again.)
            if (ReferenceEquals(entry, outcome.Applied))
            {
                ApplyReceivedEntry(entry);
            }
            else if (entry.Type == "file")
            {
                // Not for the clipboard, but its bytes are still wanted: the
                // ask when a device connects went out before this batch came.
                HandleIncomingFileEntry(entry, applyToClipboard: false);
            }
        }
    }

    // Puts a received entry on this PC's clipboard (a file's once its bytes
    // are here, asking for them if they aren't). live: it came as an "entry"
    // message; one of a batch then waits for the rest (see CollectBatchMember).
    // Synced entries keep applying only the newest, batch or not.
    private void ApplyReceivedEntry(ClipboardEntry entry, bool live = false)
    {
        if (live && entry.Batch != null)
        {
            CollectBatchMember(entry);
        }
        else if (entry.Type == "file")
        {
            // Same handling as a live entry: if we don't have the bytes, ask
            // the whole network for them, not just whoever we're reconciling
            // with.
            HandleIncomingFileEntry(entry);
        }
        else
        {
            QueueReceived(entry);
        }
    }

    // Queues a received entry (in history already) for the clipboard - unless
    // what ClipLink last wrote there, or last saw copied here, already is that
    // content (LastWrite): this PC's own copy echoed back by another device
    // (an older build re-sends what it was given), say. Then it's only
    // listed - as one card with its twin - and not announced either.
    // unlessChangedSince: only if nothing newer went on the clipboard since
    // (see ClipboardSync.ChangedSince). Returns whether it was queued.
    private bool QueueReceived(ClipboardEntry entry, ClipboardMark? unlessChangedSince = null)
    {
        if (clipboardSync.Holds(ContentPrint.Key(entry)))
        {
            Console.WriteLine($"[clip] {entry.Type} entry from {DeviceLabel.ShortId(entry.DeviceId)} is what the clipboard already holds - not applied again");
            historyAccess.MarkQuiet(entry.Key());
            NotifyHistoryChanged();
            return true;
        }
        return clipboardSync.addToQueue(entry.Content, entry.Type, fromElsewhere: entry.DeviceId != ownId, unlessChangedSince);
    }

    // ---- version 2 sync -------------------------------------------------------
    //
    // On a version 2 connection (both sides sent Protocol 2 in the handshake)
    // nothing big is sent on connect: each side sends a history_head with the
    // keys and times of its history and its latest tombstones, deletes what the
    // other deleted, and asks (history_request) for the entries it is missing,
    // the newest of them alone first - the convenience item, the only one that
    // goes on the clipboard - then the rest. A request is answered with one
    // history_batch, in the order the requests came.

    // A version 2 peer's history_head: what it deleted is deleted here too
    // (one history update, however many), then the entries it has that this PC
    // lacks are asked for.
    private void HandleSyncHead(string payload, PeerConnection conn)
    {
        var head = HistoryHead.ParseSync(payload);
        if (head == null)
        {
            Console.WriteLine("Received invalid history head from peer, ignoring it.");
            return;
        }
        NoteDeletingFor(conn, head.Deleted);
        int removed = ApplyDeletedKeys(head.Deleted);
        Console.WriteLine($"[sync] history head from {DeviceLabel.ShortId(conn.PeerDeviceId)}: {head.Keys.Count} entries, {head.Deleted.Count} deleted ({removed} removed here)");
        AskForMissing(conn, head);
    }

    // Keys deleted on another device: remembered as deleted here (even when this
    // PC never had the entry), their entries removed from history and from any
    // stack, with what a local delete does besides - and never the clipboard.
    // One history update for all. Returns how many entries were removed.
    private int ApplyDeletedKeys(IReadOnlyCollection<string> keys)
    {
        if (keys.Count == 0) return 0;
        var removed = historyAccess.RemoveMany(keys);
        ForgetPendingApplies(removed);
        foreach (var entry in removed)
        {
            DeleteOpenCopies(OpenFolderFor(entry));
        }
        if (removed.Count > 0) NotifyHistoryChanged();
        return removed.Count;
    }

    // "delete" from a version 2 peer: the user deleted these entries there.
    // Not sent on again: the heads carry deletions to the devices that were off.
    private void HandleDelete(string payload, PeerConnection conn)
    {
        if (conn.Protocol < 2 || !trustStore.IsTrusted(conn.PeerDeviceId))
        {
            Console.WriteLine($"[sync] ignored a delete from {DeviceLabel.ShortId(conn.PeerDeviceId)}: not a trusted version 2 peer");
            return;
        }
        var keys = KeysMessage.Parse(payload);
        NoteDeletingFor(conn, keys);
        int removed = ApplyDeletedKeys(keys);
        Console.WriteLine($"[sync] {DeviceLabel.ShortId(conn.PeerDeviceId)} deleted {keys.Count} item(s), {removed} removed here");
    }

    // Asks conn for what its head lists and this PC lacks. The requests (the
    // newest item alone, then the rest in requests of at most
    // SyncRequests.MaxKeysPerRequest) go out back to back, without waiting for
    // an answer; their answers make one stack (see BatchGroups.ApplyAnswer). The keys are
    // pending (not asked of another device) until answered. One thread at a
    // time, so the queue's order is the order they were written in.
    // allowConvenience false: none of it is the convenience item (see
    // SyncRequests.Reserve).
    private void AskForMissing(PeerConnection conn, HistoryHead.SyncHead head, bool allowConvenience = true)
    {
        var local = historyAccess.GetHistory();
        var have = local.Select(entry => entry.Key()).ToHashSet();
        var localTimes = local.Select(entry => HistoryHead.UnixMs(entry.Timestamp)).ToList();
        lock (askGate)
        {
            var plan = syncRequests.Reserve(conn, head, have.Contains, historyAccess.IsKeyDeleted, localTimes, Environment.TickCount64, allowConvenience);
            if (plan.Requests.Count == 0) return;
            // Before the first request leaves, so its answer finds the stack's size.
            historyAccess.BeginSync(conn, plan.Wanted);
            Console.WriteLine($"[sync] asking {DeviceLabel.ShortId(conn.PeerDeviceId)} for {plan.Wanted} missing item(s) in {plan.Requests.Count} request(s)");
            foreach (var request in plan.Requests)
            {
                SendEnvelope(conn, "history_request", Wire.Envelope("history_request", new KeysMessage(request.Keys.ToList())));
            }
        }
    }

    // The answer to the oldest open request of conn: its new entries go into
    // history as one unit (one write, one update), like a version 1 batch. Only
    // the answer to the convenience request puts something on the clipboard -
    // its newest new entry, once, with what a received item does besides (a
    // notification, asking for a file's bytes) - unless another convenience
    // item was put on the clipboard less than 90 seconds ago and this one is
    // not newer (two devices answering at once: see BatchGroups.ApplyAnswer).
    // The rest is not announced and not applied; a file's bytes are still asked for.
    private void HandleSyncAnswer(List<ClipboardEntry> entries, PeerConnection conn, SyncRequests.Request request, bool last)
    {
        var outcome = HistoryBatch.Apply(entries,
            isAcceptable: entry =>
            {
                if (SigningService.Verify(entry, entry.DeviceId) && trustStore.IsTrusted(entry.DeviceId)) return true;
                Console.WriteLine("Received message with invalid signature from peer.");
                return false;
            },
            isDeleted: historyAccess.isEntryDeleted,
            add: batch => historyAccess.AddAnswer(batch, conn, request.Convenience, last),
            changed: NotifyHistoryChanged);
        Console.WriteLine($"[sync] answer from {DeviceLabel.ShortId(conn.PeerDeviceId)}{(request.Convenience ? " (newest item)" : "")}: {outcome.Added.Count} new, {outcome.Duplicates} known, {outcome.Deleted} deleted here, {outcome.Rejected} rejected");
        if (request.Convenience && outcome.Applied == null && outcome.Added.Count > 0)
        {
            Console.WriteLine("[sync] newest item not put on the clipboard: it is not newer than everything here, or another one went there a moment ago (stored quietly)");
        }
        foreach (var entry in outcome.Added)
        {
            if (ReferenceEquals(entry, outcome.Applied))
            {
                ApplyReceivedEntry(entry);
            }
            else if (entry.Type == "file")
            {
                HandleIncomingFileEntry(entry, applyToClipboard: false);
            }
        }
    }

    // The answer to a request that had expired (nobody answered in 90 seconds):
    // its new entries are stored quietly, the way an ordinary answer's would be
    // but with nothing on the clipboard, no notification and no stack. A file's
    // bytes are still asked for.
    private void HandleLateAnswer(List<ClipboardEntry> entries, PeerConnection conn)
    {
        var outcome = HistoryBatch.Apply(entries,
            isAcceptable: entry =>
            {
                if (SigningService.Verify(entry, entry.DeviceId) && trustStore.IsTrusted(entry.DeviceId)) return true;
                Console.WriteLine("Received message with invalid signature from peer.");
                return false;
            },
            isDeleted: historyAccess.isEntryDeleted,
            add: historyAccess.AddLate,
            changed: NotifyHistoryChanged);
        Console.WriteLine($"[sync] late answer from {DeviceLabel.ShortId(conn.PeerDeviceId)}: {outcome.Added.Count} new, {outcome.Duplicates} known, {outcome.Deleted} deleted here, {outcome.Rejected} rejected (stored quietly)");
        foreach (var entry in outcome.Added)
        {
            if (entry.Type == "file") HandleIncomingFileEntry(entry, applyToClipboard: false);
        }
    }

    // "history_request": the entries for these keys go back in ONE history_batch,
    // newest first, the keys this PC no longer has skipped - an empty batch when
    // it has none, so the asker stops waiting. Over BLE the answer is bounded
    // (LinkPolicy.ForAnswer). Written here, on the connection's
    // read loop, so answers leave in the order the requests came.
    private void HandleHistoryRequest(string payload, PeerConnection conn)
    {
        if (conn.Protocol < 2 || !trustStore.IsTrusted(conn.PeerDeviceId))
        {
            Console.WriteLine($"[sync] ignored a history request from {DeviceLabel.ShortId(conn.PeerDeviceId)}: not a trusted version 2 peer");
            return;
        }
        var keys = KeysMessage.Parse(payload).ToHashSet();
        var peer = SyncFor(conn);
        var answer = conn.Link.ForAnswer(historyAccess.GetHistory()
            .Where(entry => keys.Contains(entry.Key()) && peer.Takes(entry)))
            .ToList();
        Console.WriteLine($"[sync] {DeviceLabel.ShortId(conn.PeerDeviceId)} asked for {keys.Count} item(s), sending {answer.Count}");
        SendEnvelope(conn, "history_batch", Wire.Envelope("history_batch", answer), OutboxLane.History);
    }

    // Tells every connected version 2 peer the user deleted these entries here
    // (at most KeysMessage.MaxKeys to a message). An older peer is not told: it
    // keeps its copy, and what it offers again is refused by the deleted list.
    private void BroadcastDelete(IReadOnlyList<string> keys)
    {
        if (keys.Count == 0) return;
        var peers = connectionsByDeviceId.Values.Where(conn => conn.Protocol >= 2).ToList();
        foreach (string payload in KeysMessage.Serialize(keys))
        {
            var envelope = Wire.Envelope("delete", payload);
            foreach (var conn in peers)
            {
                SendEnvelope(conn, "delete", envelope);
            }
            DualSend("delete", envelope, conn => conn.Protocol >= 2);
        }
    }

    // Asks every other connected version 2 device for what is still missing
    // here: conn's requests were lost, and its keys are no longer pending. Each
    // is asked from its last head. convenience: one of the lost requests was for
    // the convenience item, which has not been handled.
    private void AskAgain(PeerConnection conn, bool convenience)
    {
        if (stopping.IsCancellationRequested) return;
        foreach (var other in connectionsByDeviceId.Values.Where(other => other != conn && other.Protocol >= 2).ToList())
        {
            if (syncRequests.LastHead(other) is { } head) AskForMissing(other, head, allowConvenience: convenience);
        }
    }

    // A request nobody answered in SyncRequests.TimeoutMs expires (it stays
    // queued as a marker for its late answer), and so is a stack's waiting for
    // it - and for the batch a version 1 head promised. Not asked again of the
    // same device (its next connection does that). Runs on a timer that exists
    // anyway. now: the clock in ms (a test sets it).
    internal void ExpireSyncRequests(long? now = null)
    {
        now ??= Environment.TickCount64;
        bool changed = false;
        foreach (PeerConnection conn in syncRequests.Expire(now.Value, SyncRequests.TimeoutMs))
        {
            Console.WriteLine($"[sync] a request to {DeviceLabel.ShortId(conn.PeerDeviceId)} went unanswered and was dropped");
            if (syncRequests.Open(conn) == 0) changed |= historyAccess.EndSync(conn);
        }
        changed |= historyAccess.ExpireHeads(now.Value, SyncRequests.TimeoutMs);
        if (changed) NotifyHistoryChanged();
    }

    // One message to a peer (made by Wire.Envelope; type only names it in the
    // log), in the order this is called (within its lane, on a BLE link: see
    // LinkOutbox). A failure is logged; the connection's read loop notices a
    // dead link.
    private static void SendEnvelope(PeerConnection conn, string type, ReadOnlyMemory<byte> envelope, OutboxLane lane = OutboxLane.Live)
    {
        string peerShort = DeviceLabel.ShortId(conn.PeerDeviceId);
        _ = conn.Send(envelope, lane).ContinueWith(t =>
        {
            Console.WriteLine($"[sync] failed sending {type} to {peerShort}: {t.Exception?.GetBaseException().Message}");
        }, TaskContinuationOptions.OnlyOnFaulted);
    }

    // The peer removed this device, or ignored its request: it no longer trusts
    // it ("unpair"). Dropping it here too ends its redialling - trust that is only
    // on one side never became a pairing, and only ever produced a request at the
    // other end. Only a peer can say this about itself: the message came over
    // its proven session, and all it changes is whether this device trusts it.
    private void HandleUnpair(PeerConnection conn)
    {
        string peer = conn.PeerDeviceId;
        if (!trustStore.IsTrusted(peer)) return;
        Console.WriteLine($"[pair] {DeviceLabel.ShortId(peer)} removed this device - it is no longer trusted here either");
        trustStore.Untrust(peer);
        historyFloors.Drop(peer);
        headMarks.Forget(peer);
        // Whichever slot it came in: the map's link goes too.
        if (connectionsByDeviceId.TryRemove(peer, out var mapped)) mapped.Close();
        conn.Close();
        CloseStandbyOf(peer);
        BleKeysPeerRemoved(peer);
        NotifyDevicesChanged();
    }

    // Tells the peer it is no longer trusted here, then closes the connection.
    // Best effort: a peer that is gone, or an older build (which ignores a message
    // it does not know), is left to RequestQuiet.
    private static void SendUnpairAndClose(PeerConnection conn)
    {
        var envelope = Wire.Envelope("unpair", "{}");
        _ = Task.Run(async () =>
        {
            try
            {
                await conn.Send(envelope);
                await Task.Delay(300); // let it leave before the socket goes
            }
            catch (Exception ex)
            {
                Console.WriteLine($"[pair] couldn't tell {DeviceLabel.ShortId(conn.PeerDeviceId)} it was removed: {ex.Message}");
            }
            finally
            {
                conn.Close();
            }
        });
    }

    // applyToClipboard false: only make sure the bytes are on their way (a
    // batch's older file entries); the entry then isn't put on the clipboard
    // when they arrive.
    private void HandleIncomingFileEntry(ClipboardEntry entry, bool applyToClipboard = true)
    {
        if (ParseFileEntry(entry) is not { } payload) return;

        if (fileStore.Exists(payload.FileHash))
        {
            // already have these exact bytes locally — apply right away
            if (applyToClipboard) QueueReceived(entry);
            return;
        }

        // don't have it yet — remember to apply it once file_chunk messages for
        // this hash finish arriving and verify, and ask every connected peer
        // (not just whoever handed us this entry) whether they have it. Not
        // when the clipboard already holds that file (see QueueReceived).
        if (applyToClipboard)
        {
            if (clipboardSync.Holds(ContentPrint.File(payload.FileHash)))
            {
                QueueReceived(entry); // (only marks it quiet)
            }
            else
            {
                fileTransferState.PendingEntries[payload.FileHash] = new PendingApply(entry, Environment.TickCount64, clipboardSync.Sequence);
            }
        }
        SendFileRequest(payload.FileHash, connectionsByDeviceId.Values);
    }

    // A received file entry's payload, or null (logged) when it is
    // malformed. A 0-byte file is made here on the way (nothing to receive).
    private FilePayload? ParseFileEntry(ClipboardEntry entry)
    {
        FilePayload? payload;
        try
        {
            payload = JsonSerializer.Deserialize<FilePayload>(entry.Content);
        }
        catch (JsonException) { payload = null; }

        if (payload == null || !FileStore.IsValidHash(payload.FileHash))
        {
            Console.WriteLine("Received malformed file entry from peer.");
            return null;
        }

        if (FileStore.IsEmptyFile(payload) && !fileStore.Exists(payload.FileHash))
        {
            // Nothing to receive: made here, not asked for (see
            // FileStore.CreateEmpty).
            CreateEmptyFile(payload);
        }
        return payload;
    }

    // A 0-byte file's blob, made here - best effort: if it can't be, the
    // entry waits for its bytes as any other would.
    private void CreateEmptyFile(FilePayload payload)
    {
        try
        {
            fileStore.CreateEmpty(payload);
            Console.WriteLine($"[file] {payload.FileHash[..12]}... is an empty file - made here, nothing to receive");
            NotifyHistoryChanged(); // it's available now
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            Console.WriteLine($"[file] couldn't make the empty file {payload.FileHash[..12]}...: {ex.Message}");
        }
    }

    private static void SendFileRequest(string fileHash, IEnumerable<PeerConnection> to)
    {
        var envelope = Wire.Envelope("file_request", new FileRequestMessage(fileHash));
        foreach (var conn in to.Where(conn => conn.Link.CarriesFiles))
        {
            _ = conn.Send(envelope);
        }
    }

    // Asks a peer that just connected for every file this PC is still
    // missing: a newly received item's whose transfer broke off or failed,
    // and any older item's whose bytes never came (ClipLink quit, or the PC
    // slept, mid-transfer, say). Nothing else would ever ask for them again,
    // and the item would stay unavailable until it left history - restarts
    // included.
    private void RequestMissingFiles(PeerConnection conn)
    {
        if (!conn.Link.CarriesFiles) return; // (asked again once an IP link is back)
        var wanted = MissingFiles();
        foreach (var (hash, pending) in fileTransferState.PendingEntries)
        {
            // One whose entry has left history (trimmed, deleted) waits for nothing.
            if (historyAccess.isEntryDeleted(pending.Entry) || !historyAccess.isEntryInHistory(pending.Entry))
            {
                fileTransferState.PendingEntries.TryRemove(new KeyValuePair<string, PendingApply>(hash, pending));
                continue;
            }
            wanted.Add(hash);
        }
        var asking = wanted.Where(hash => !fileStore.Exists(hash) && !incomingFiles.IsReceiving(hash) && Fits(hash)).ToList();
        if (asking.Count == 0) return;
        Console.WriteLine($"[file] asking {DeviceLabel.ShortId(conn.PeerDeviceId)} for {asking.Count} missing file(s)");
        foreach (string hash in asking)
        {
            SendFileRequest(hash, new[] { conn });
        }
    }

    // Whether fileHash's file would leave enough disk free (see DiskRoom): one
    // that wouldn't is not asked for, only to be turned away.
    private bool Fits(string fileHash) => DiskRoom.Fits(FileSizeOf(fileHash) ?? 0, fileStore.FreeBytes());

    // The files history entries point at whose bytes aren't here. A 0-byte
    // one is never missing: it's made here, not received (see
    // CreateEmptyFile).
    private HashSet<string> MissingFiles()
    {
        var missing = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var entry in historyAccess.GetHistory())
        {
            if (FilePayloadOf(entry) is FilePayload payload && FileStore.IsValidHash(payload.FileHash)
                && !FileStore.IsEmptyFile(payload) && !IsStored(payload))
            {
                missing.Add(payload.FileHash);
            }
        }
        return missing;
    }

    // Whether an item still waits on fileHash's bytes - one just received,
    // or an older one (see MissingFiles).
    private bool IsWanted(string fileHash) =>
        (fileTransferState.PendingEntries.TryGetValue(fileHash, out var pending) && !historyAccess.isEntryDeleted(pending.Entry))
        || MissingFiles().Contains(fileHash);

    // How often a file is asked for again between successes - see
    // RequestAgain.
    private const int MaxFileRetries = 3;

    // Asks from for fileHash again after a transfer of it came to nothing -
    // failed its hash check, broke off, or was turned away - while an item
    // still wants it and nobody is sending it. Only MaxFileRetries times
    // between successes: a sender whose copy is bad would otherwise be asked
    // forever. A peer connecting asks once more anyway (see
    // RequestMissingFiles).
    private void RequestAgain(string fileHash, IEnumerable<PeerConnection> from)
    {
        var live = from.ToList();
        if (stopping.IsCancellationRequested
            || fileStore.Exists(fileHash) || incomingFiles.IsReceiving(fileHash) || !IsWanted(fileHash))
        {
            return;
        }
        // (For the card: nobody to ask until a device connects. A file that
        // wouldn't fit isn't asked for either: the sender would only stream
        // it in full, to be turned away - see RequestMissingFiles.)
        if (live.Count == 0 || !Fits(fileHash))
        {
            NoteTransfer(fileHash, TransferPhase.NoSender);
            return;
        }
        int tries = fileTransferState.Retries.AddOrUpdate(fileHash, 1, (_, previous) => previous + 1);
        if (tries > MaxFileRetries)
        {
            if (tries == MaxFileRetries + 1)
            {
                Console.WriteLine($"[file] giving up on {fileHash[..12]}... until a device connects");
            }
            NoteTransfer(fileHash, TransferPhase.NoSender);
            return;
        }
        Console.WriteLine($"[file] asking for {fileHash[..12]}... again ({tries} of {MaxFileRetries})");
        NoteTransfer(fileHash, TransferPhase.Retrying);
        SendFileRequest(fileHash, live);
    }

    // What GetTransfers says about fileHash until a stream of it starts.
    private void NoteTransfer(string fileHash, TransferPhase phase)
    {
        fileTransferState.Notes[fileHash] = (phase, Environment.TickCount64);
        NotifyTransfersChanged();
    }

    // The files conn was still sending can't be resumed, only started over
    // - by another peer that has them, or by this one once it's back (see
    // RequestMissingFiles). Once its read loop has ended: by then every
    // chunk it delivered has been handled.
    private void AbandonTransfersFrom(PeerConnection conn)
    {
        try
        {
            var abandoned = incomingFiles.AbandonAll(conn);
            if (abandoned.Count == 0) return;
            Console.WriteLine($"[file] {abandoned.Count} file transfer(s) from {DeviceLabel.ShortId(conn.PeerDeviceId)} broke off");
            NotifyTransfersChanged();
            var others = connectionsByDeviceId.Values.Where(other => other != conn).ToList();
            foreach (string hash in abandoned)
            {
                RequestAgain(hash, others);
            }
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[file] couldn't tidy up the transfers from {DeviceLabel.ShortId(conn.PeerDeviceId)}: {ex.GetType().Name}: {ex.Message}");
        }
    }

    // A sender that paces its streams gives one up when this PC acknowledges
    // nothing for its timeout while the link stays up - a write held up, say.
    // No more chunks come then, so with nothing new for a while and
    // everything that came written, the stream is given up here too and the
    // file asked for again (see IncomingFiles.AbandonStalled). An older
    // sender never stops part-way on a live link, so its streams are left
    // alone. With each heartbeat, on a timer thread.
    private void AbandonStalledTransfersFrom(PeerConnection conn)
    {
        if (!conn.FileAck) return;
        try
        {
            var stalled = incomingFiles.AbandonStalled(conn, options.FileStallTimeout, Environment.TickCount64);
            if (stalled.Count == 0) return;
            Console.WriteLine($"[file] {stalled.Count} file transfer(s) from {DeviceLabel.ShortId(conn.PeerDeviceId)} stopped part-way - asking again");
            NotifyTransfersChanged();
            foreach (string hash in stalled)
            {
                RequestAgain(hash, connectionsByDeviceId.Values);
            }
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[file] couldn't check the transfers from {DeviceLabel.ShortId(conn.PeerDeviceId)}: {ex.GetType().Name}: {ex.Message}");
        }
    }

    private void HandleFileRequest(string payloadJson, PeerConnection requestingConn)
    {
        FileRequestMessage? request;
        try
        {
            request = JsonSerializer.Deserialize<FileRequestMessage>(payloadJson);
        }
        catch (JsonException) { request = null; }
        // Only ever a hash of something in FileStore - never a path to
        // whatever file a peer names (see FileStore.IsValidHash).
        if (request == null || !FileStore.IsValidHash(request.FileHash)) return;

        if (fileStore.Exists(request.FileHash))
        {
            Console.WriteLine($"[file] {DeviceLabel.ShortId(requestingConn.PeerDeviceId)} requested {request.FileHash[..12]}... - we have it, streaming");
            _ = StreamFileToPeer(requestingConn, fileStore.GetPath(request.FileHash), request.FileHash);
        }
        else
        {
            Console.WriteLine($"[file] {DeviceLabel.ShortId(requestingConn.PeerDeviceId)} requested {request.FileHash[..12]}... - don't have it, ignoring");
        }
        // if we don't have it either, just don't respond — the requester
        // already broadcast to everyone else too; someone else might have it
    }

    // One chunk of a file conn is streaming, as a string: the old way, for a
    // message FileChunk doesn't read (see there). Which chunks are written,
    // and which ignored, is IncomingFiles' to say: one sender's stream per
    // file, from chunk 0, with no gaps.
    private ValueTask HandleFileChunk(string payloadJson, PeerConnection conn)
    {
        FileChunkMessage? chunk;
        try
        {
            chunk = JsonSerializer.Deserialize<FileChunkMessage>(payloadJson);
        }
        catch (JsonException) { chunk = null; }
        // (Nothing to acknowledge without a valid hash: no stream is sent
        // under one.)
        if (chunk == null || !FileStore.IsValidHash(chunk.FileHash)) return default;
        if (chunk.DataBase64 == null)
        {
            AckChunk(conn, chunk.FileHash, chunk.ChunkIndex);
            return default;
        }

        byte[] chunkBytes;
        try
        {
            // "" is no bytes: a 0-byte file's one chunk.
            chunkBytes = Convert.FromBase64String(chunk.DataBase64);
        }
        catch (FormatException)
        {
            AckChunk(conn, chunk.FileHash, chunk.ChunkIndex);
            return default;
        }
        return ReceiveChunkAsync(conn, chunk.FileHash, chunk.ChunkIndex, chunk.IsLast, ChunkData.Of(chunkBytes));
    }

    // The same, read from its bytes. A chunk that would only be ignored
    // (another sender's copy of a file already arriving, say) isn't even
    // decoded.
    private ValueTask HandleFileChunk(FileChunk chunk, PeerConnection conn)
    {
        // (Nothing to acknowledge without a valid hash: no stream is sent
        // under one.)
        if (chunk.FileHash is not { } hash || !FileStore.IsValidHash(hash)) return default;
        if (!chunk.HasData)
        {
            AckChunk(conn, hash, chunk.ChunkIndex);
            return default;
        }
        if (incomingFiles.WouldIgnore(conn, hash, chunk.ChunkIndex))
        {
            AckChunk(conn, hash, chunk.ChunkIndex);
            ChunkIgnored(conn, hash, chunk.ChunkIndex, chunk.IsLast);
            return default;
        }
        if (!chunk.TryDecode(out var data))
        {
            AckChunk(conn, hash, chunk.ChunkIndex);
            return default;
        }
        return ReceiveChunkAsync(conn, hash, chunk.ChunkIndex, chunk.IsLast, data);
    }

    // A chunk's bytes to IncomingFiles (which releases them). It is written
    // off the read loop, by the file's writer: how a stream ends - stored,
    // or failed in writing or in its check - comes to OnTransferCompleted.
    // Waits only while that file's write queue is full.
    private async ValueTask ReceiveChunkAsync(PeerConnection conn, string fileHash, int chunkIndex, bool isLast, ChunkData data)
    {
        IncomingFiles.Result result;
        try
        {
            result = await incomingFiles.ReceiveAsync(conn, fileHash, chunkIndex, isLast, data);
        }
        catch
        {
            // (Logged where the message was handled.) Done with all the
            // same: unacknowledged, it would stall a sender that paces.
            AckChunk(conn, fileHash, chunkIndex);
            throw;
        }
        // Written is acknowledged once it is on disk (OnChunkDone); anything
        // else is done with already.
        if (result.Outcome != IncomingFiles.Outcome.Written) AckChunk(conn, fileHash, chunkIndex);
        switch (result.Outcome)
        {
            case IncomingFiles.Outcome.Written when chunkIndex == 0:
                Console.WriteLine($"[file] receiving {fileHash[..12]}... from {DeviceLabel.ShortId(conn.PeerDeviceId)}");
                fileTransferState.Notes.TryRemove(fileHash, out _);
                NotifyTransfersChanged();
                break;
            case IncomingFiles.Outcome.Stored or IncomingFiles.Outcome.Failed or IncomingFiles.Outcome.NoRoom:
                // (Stored here: a transfer IncomingFiles.Receive started,
                // never the engine's, but told the same way. Failed: a gap,
                // or no file for it. NoRoom: turned away at its start.)
                TransferEnded(conn, fileHash, result);
                break;
            case IncomingFiles.Outcome.Ignored:
                ChunkIgnored(conn, fileHash, chunkIndex, isLast);
                break;
        }
    }

    private void ChunkIgnored(PeerConnection conn, string fileHash, int chunkIndex, bool isLast)
    {
        // The rest of a stream turned away for disk space: asked again, the
        // sender would only stream it in full once more.
        if (incomingFiles.IsNoRoomTail(conn, fileHash, chunkIndex, isLast)) return;
        // The end of a stream this PC couldn't use - one under way when
        // another sender's copy failed, say, which this sender then ignored
        // the request for. With nobody else sending the file now, this one
        // may as well start over.
        if (isLast) RequestAgain(fileHash, new[] { conn });
    }

    // A chunk from conn is done with: written (IncomingFiles.ChunkDone, on
    // the file's writer), or ignored, failed or unreadable (on the read
    // loop). A sender that announced "file-ack" waits for this before it
    // sends more than a few chunks ahead (see FileFlow), so every chunk it
    // sends is acknowledged, whatever became of it: one left out would stall
    // its stream until it gave up. Ignored chunks are acknowledged too, so a
    // stream this PC doesn't use still runs to its end, as it always did
    // (and its end may ask that sender again - see ChunkIgnored). A peer
    // that didn't announce it is sent nothing: it wouldn't know the message.
    private static void AckChunk(PeerConnection conn, string fileHash, int chunkIndex)
    {
        if (!conn.FileAck) return;
        _ = conn.Send(FileAckMessage.Envelope(fileHash, chunkIndex)).ContinueWith(
            // A link that has gone: its read loop says so, once.
            task => _ = task.Exception, TaskContinuationOptions.OnlyOnFaulted);
    }

    private void OnChunkDone(object owner, string fileHash, int chunkIndex)
    {
        if (owner is PeerConnection conn) AckChunk(conn, fileHash, chunkIndex);
    }

    // A peer's file_ack: it is done with a stream's chunks up to ChunkIndex,
    // so the stream sending them may go on (see StreamFileToPeer). One for a
    // stream that isn't being sent to it, or has ended, is ignored. It only
    // paces sending: nothing is stored or deleted because of it.
    private void HandleFileAck(string payloadJson, PeerConnection conn)
    {
        if (FileAckMessage.Parse(payloadJson) is not { } ack) return;
        sendWindows.Ack(conn, ack.FileHash, ack.ChunkIndex);
    }

    // How a queued stream ended (IncomingFiles.Completed), on its writer.
    private void OnTransferCompleted(object owner, string fileHash, IncomingFiles.Result result)
    {
        if (owner is PeerConnection conn) TransferEnded(conn, fileHash, result);
    }

    private void TransferEnded(PeerConnection conn, string fileHash, IncomingFiles.Result result)
    {
        string shortHash = fileHash[..12];
        switch (result.Outcome)
        {
            case IncomingFiles.Outcome.Stored:
                fileTransferState.Retries.TryRemove(fileHash, out _);
                fileTransferState.Notes[fileHash] = (TransferPhase.Done, Environment.TickCount64);
                Console.WriteLine($"[file] received {shortHash}... - verified, saved");
                NotifyHistoryChanged(); // its entry's bytes are here now
                NotifyTransfersChanged();
                if (!TryFulfillPendingEntry(fileHash)
                    && historyAccess.DeleteFileIfUnused(fileHash))
                {
                    // Its history item was deleted while these bytes were
                    // on their way (nothing waits to apply them, and
                    // nothing in history refers to them) - kept, they'd sit
                    // in FileStore forever.
                    Console.WriteLine($"[file] {shortHash}... is no longer in history - discarded");
                }
                break;
            case IncomingFiles.Outcome.Failed:
                // Corrupted in transit or tampered with (the signed entry's
                // hash is what's trusted, not whatever bytes showed up), a
                // stream with a gap, or a disk error. Its entry still waits:
                // another peer's copy, or this one's next stream, may be
                // intact - so ask again.
                Console.WriteLine($"[file] {shortHash}... from {DeviceLabel.ShortId(conn.PeerDeviceId)}: {result.Reason} - discarded");
                RequestAgain(fileHash, connectionsByDeviceId.Values);
                NotifyTransfersChanged();
                break;
            case IncomingFiles.Outcome.NoRoom:
                // Not asked for again: every sender would stream it in full,
                // to be turned away the same way. A device connecting asks
                // once it fits (see RequestMissingFiles).
                Console.WriteLine($"[file] {shortHash}... from {DeviceLabel.ShortId(conn.PeerDeviceId)}: {result.Reason} - refused");
                NoteTransfer(fileHash, TransferPhase.NoSender);
                break;
        }
    }

    // How big the file with this hash is meant to be, from its entry: one
    // waiting for these bytes, or one in history. Null if none says.
    private long? FileSizeOf(string fileHash)
    {
        if (fileTransferState.PendingEntries.TryGetValue(fileHash, out var pending) && FilePayloadOf(pending.Entry) is { FileSize: > 0 } waiting)
        {
            return waiting.FileSize;
        }
        foreach (var entry in historyAccess.GetHistory())
        {
            if (FilePayloadOf(entry) is { FileSize: > 0 } payload && string.Equals(payload.FileHash, fileHash, StringComparison.OrdinalIgnoreCase))
            {
                return payload.FileSize;
            }
        }
        return null;
    }

    private void NotifyTransfersChanged() => Raise(TransfersChanged, nameof(TransfersChanged));

    // FileStore can gain a blob through more than one path — chunk-stream
    // completion (above), but also a device's own local capture of a file it
    // happens to have independently obtained (e.g. self-detecting the same
    // file another process just applied, on a shared clipboard during local
    // testing — or, in principle, any other future path that populates
    // FileStore). Whichever way a hash becomes available, a pending entry
    // waiting on exactly that hash should get applied — not just when the
    // chunk-reassembly path happens to be the one that completed it. Not if
    // the user deleted that entry meanwhile - deleting never touches the
    // clipboard (see ForgetPendingApplies, which this backs up if the bytes
    // land mid-delete) - nor if it left history, something else went on the
    // clipboard since it was received, or the bytes took more than ten
    // minutes (see PendingApply): a slow file mustn't overwrite what is newer.
    // Returns whether an entry was waiting for them.
    private bool TryFulfillPendingEntry(string fileHash)
    {
        // A batch waiting on these bytes may be complete now.
        CheckBatches();
        if (!fileTransferState.PendingEntries.TryRemove(fileHash, out var pending)) return false;
        var entry = pending.Entry;
        if (historyAccess.isEntryDeleted(entry) || !historyAccess.isEntryInHistory(entry)) return false;
        if (!pending.IsDue(Environment.TickCount64, clipboardSync.Sequence))
        {
            Console.WriteLine($"[file] {fileHash[..12]}... arrived after something newer went on the clipboard, or too late - stored, not applied");
            return true;
        }
        QueueReceived(entry);
        return true;
    }

    // Deleting never touches the clipboard - so a deleted file entry whose
    // bytes are still arriving mustn't be applied once they finish. Only
    // drops a pending apply for that exact entry.
    private void ForgetPendingApplies(List<ClipboardEntry> removed)
    {
        // (A batch whose members were all deleted is only kept - none are now.)
        CheckBatches();
        foreach (var entry in removed)
        {
            string? fileHash = HistoryAccess.FileHashOf(entry);
            if (fileHash != null && fileTransferState.PendingEntries.TryGetValue(fileHash, out var pending) && pending.Entry == entry)
            {
                fileTransferState.PendingEntries.TryRemove(new KeyValuePair<string, PendingApply>(fileHash, pending));
            }
        }
    }

    // Reads a file incrementally and sends it as a sequence of file_chunk
    // envelopes — bounded memory (one chunk at a time) regardless of the
    // file's total size, unlike embedding the whole thing in one message.
    //
    // To a peer that acknowledges chunks (conn.FileAck), at most
    // SendWindow.Size chunks are ever sent and not yet acknowledged: a phone
    // that takes them in more slowly than the network brings them no longer
    // piles the rest of the file up in memory (see FileFlow). With no ack for
    // SendWindow.AckTimeout the stream is given up on, as if cut off; the
    // receiver asks again. To any other peer, as fast as the link takes them.
    // The same for a file pushed when it's copied and one sent because it
    // was asked for.
    private async Task StreamFileToPeer(PeerConnection conn, string filePath, string fileHash)
    {
        if (!MayStream(conn, filePath, fileHash)) return;
        // Per link: one parked mid-stream is cut (CutStreamsTo) and the file
        // asked for again over the link that took its place.
        string key = $"{conn.PeerDeviceId}:{conn.SessionTag}:{fileHash}";
        if (!fileTransferState.StreamingInFlight.TryAdd(key, 0))
        {
            // Already streaming this exact file to this exact peer - see
            // StreamingInFlight's field comment.
            return;
        }
        const int chunkSize = 256 * 1024;
        string shortPeer = DeviceLabel.ShortId(conn.PeerDeviceId);
        // Opened before the first chunk, so no ack can come before it; a
        // stream of this file to this peer starts with a count of its own.
        SendWindow? acks = conn.FileAck ? sendWindows.Open(conn, fileHash) : null;
        using var ends = CancellationTokenSource.CreateLinkedTokenSource(conn.Closed, StreamsCutOn(conn));
        Console.WriteLine($"[file] sending {fileHash[..12]}... to {shortPeer}{(acks != null ? " (paced by acks)" : "")}");
        try
        {
            using var stream = File.OpenRead(filePath);
            byte[] buffer = new byte[chunkSize];
            int chunkIndex = 0;
            int bytesRead;
            while ((bytesRead = await stream.ReadAsync(buffer, 0, chunkSize)) > 0)
            {
                bool isLast = stream.Position >= stream.Length;
                byte[] chunkBytes = bytesRead == chunkSize ? buffer : buffer[..bytesRead];
                var chunkMsg = new FileChunkMessage(fileHash, chunkIndex, isLast, Convert.ToBase64String(chunkBytes));
                if (acks != null)
                {
                    await acks.WaitForRoomAsync(options.FileAckTimeout, ends.Token);
                    acks.Sending();
                }
                ends.Token.ThrowIfCancellationRequested();
                await conn.Send(Wire.Envelope("file_chunk", chunkMsg));
                chunkIndex++;
            }
            if (chunkIndex == 0 && FileStore.IsEmptyFileHash(fileHash))
            {
                // A 0-byte file: one empty, final chunk, as the iOS app
                // sends (see docs/protocol.md, Empty files). Receivers now
                // make an empty file themselves and never ask for it; of the
                // older builds that do ask, Windows and iOS finish it with
                // this chunk, while Android and HarmonyOS ones refuse to
                // decode an empty chunk and go on waiting, as they always
                // have.
                var emptyChunk = new FileChunkMessage(fileHash, 0, true, "");
                acks?.Sending(); // (the first: there's room)
                await conn.Send(Wire.Envelope("file_chunk", emptyChunk));
                chunkIndex++;
            }
            Console.WriteLine($"[file] finished sending {fileHash[..12]}... to {shortPeer} ({chunkIndex} chunks)");
        }
        catch (Exception ex)
        {
            // peer disconnected mid-transfer, or the source file became
            // unreadable — nothing further to do about it, but worth logging
            // since this used to fail completely silently
            Console.WriteLine($"[file] sending {fileHash[..12]}... to {shortPeer} failed: {ex.Message}");
        }
        finally
        {
            if (acks != null) sendWindows.Close(conn, fileHash, acks);
            fileTransferState.StreamingInFlight.TryRemove(key, out _);
            // Its entry may have left history while this was sending - one
            // of more files than history keeps, shared or copied at once, or
            // deleted - and its blob, open here, couldn't be deleted then.
            // Left, it'd sit in FileStore for good; once nothing is sending
            // it, it can go.
            if (!IsBeingSent(fileHash))
            {
                historyAccess.DeleteFileIfUnused(fileHash);
            }
        }
    }

    // Whether fileHash's blob is being sent to any peer right now.
    private bool IsBeingSent(string fileHash) =>
        fileTransferState.StreamingInFlight.Keys.Any(key => key.EndsWith(":" + fileHash, StringComparison.OrdinalIgnoreCase));

    // Once, as the engine starts running - before any connection, so
    // nothing is being sent or received yet: gives each 0-byte file in
    // history the blob it may lack (one received before this build made
    // them itself - see HandleIncomingFileEntry), then deletes each blob no
    // history entry refers to, and each partly received file a transfer cut
    // short left behind. A blob can outlive its entry - more files arriving
    // at once than history keeps, or a delete that failed because a transfer
    // or an app had the blob open - and nothing else would ever delete it.
    // Best effort: never a blob history refers to, or one being sent or
    // received, and a failure here only costs disk space.
    private void TidyFileStore()
    {
        // A share caches a file's blob before its entry is in history (see
        // ShareFilesAsync). One can only be under way here if it started
        // while Faulted and Retry came mid-share: then tidying waits for the
        // next start. (A copy's blob is cached first too - see PublishLocal
        // - but the clipboard watcher only starts after this.)
        if (!shareGate.Wait(0))
        {
            Console.WriteLine("[file] a share is under way - not tidying stored files this time");
            return;
        }
        try
        {
            foreach (var entry in historyAccess.GetHistory())
            {
                if (FilePayloadOf(entry) is FilePayload payload && FileStore.IsEmptyFile(payload) && !IsStored(payload))
                {
                    CreateEmptyFile(payload);
                }
            }
            int unused = 0;
            foreach (string hash in fileStore.StoredHashes())
            {
                // (DeleteFileIfUnused checks history under its lock.)
                if (!IsBeingSent(hash) && historyAccess.DeleteFileIfUnused(hash)) unused++;
            }
            int partial = fileStore.DeletePartials(incomingFiles.IsReceiving);
            Console.WriteLine($"[file] deleted {unused} stored file(s) no history item uses, and {partial} partly received one(s)");
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[file] couldn't tidy stored files: {ex.GetType().Name}: {ex.Message}");
        }
        finally
        {
            shareGate.Release();
        }
    }

    // Without this, a connection that's been idle for a while (this app
    // only sends when the clipboard actually changes, so idle is the common
    // case) can get silently dropped by an intermediate NAT or firewall
    // along the path - especially plausible over Tailscale/WireGuard, where
    // the "connection" is really just a NAT mapping that times out without
    // periodic traffic. TCP keepalive pings keep that mapping (and any
    // stateful firewall's idea of the connection) alive without needing
    // real application data to flow. Cross-platform since .NET 5 - not a
    // Windows-only trick despite this being the Windows engine.
    private static void EnableKeepAlive(TcpClient client)
    {
        client.Client.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.KeepAlive, true);
        client.Client.SetSocketOption(SocketOptionLevel.Tcp, SocketOptionName.TcpKeepAliveTime, 20);
        client.Client.SetSocketOption(SocketOptionLevel.Tcp, SocketOptionName.TcpKeepAliveInterval, 10);
        client.Client.SetSocketOption(SocketOptionLevel.Tcp, SocketOptionName.TcpKeepAliveRetryCount, 5);
    }

    // What a connection that just opened is told about this PC's history: on
    // version 2 only the keys, times and deletions (the peer asks for what it
    // lacks), on version 1 the newest HistoryBatch.Version1MaxItems entries.
    // promoted: conn is a parked standby taking the IP link's place, so its
    // head may be a delta (see SendHead).
    private void SendHistory(PeerConnection conn, bool promoted = false)
    {
        if (conn.Protocol >= 2)
        {
            SendHead(conn, promoted);
            return;
        }
        SendHistoryBatch(conn);
    }

    private void SendHistoryBatch(PeerConnection conn)
    {
        var peer = SyncFor(conn);
        var history = HistoryBatch.ForVersion1(historyAccess.GetHistory().Where(peer.Takes).ToList());
        // With two or more entries, the newest and the keys go first, in a
        // small message the other side can show at once (the batch can be
        // many MB). Send() writes in the order it is called. Builds that do
        // not know "history_head" skip it.
        if (HistoryHead.ForBatch(history) is { } head)
        {
            _ = conn.Send(Wire.Envelope("history_head", head));
        }
        _ = conn.Send(Wire.Envelope("history_batch", history), OutboxLane.History);
    }

    // Wires up a connection for actual use - history sync, message
    // handling, disconnect cleanup. Shared by every path that ends up with
    // a live, already-trusted connection (reconnects, the TCP accept loop,
    // and AcceptPairing once the user approves a candidate).
    //
    // A connection that hasn't proven its session yet doesn't take the place
    // of one that has: the handshake's signature covers only its ephemeral
    // key, so a captured handshake of a trusted device can be replayed by
    // anyone on the network, and the replay used to replace - and close - the
    // device's real connection, every time (the device flapped, and what was
    // copied meanwhile went to a socket that couldn't read it). The new one
    // takes over once a line from it decrypts (SessionProven), which a
    // replayer can never manage; until then the proven one stays in use.
    // provenAddress: an address to store for the device once it has proven
    // itself (a replay mustn't overwrite its stored one).
    //
    // Which link wins is LinkPrecedence: a BLE link never replaces an IP one
    // (it is parked as the standby with a "ble-standby" peer, else closed
    // here), and an IP link that replaces a BLE one sends it to the standby
    // slot instead of closing it (see Retire).
    private void RegisterConnection(PeerConnection conn, string? provenAddress = null)
    {
        connectionsByDeviceId.TryGetValue(conn.PeerDeviceId, out var previous);
        var precedence = previous == null || previous == conn
            ? Precedence.Take
            : LinkPrecedence.Decide(conn.Link.Transport, previous.Link.Transport, previous.IsSessionProven, conn.Standby);
        if (precedence == Precedence.Refuse)
        {
            Console.WriteLine($"[ble] {DeviceLabel.ShortId(conn.PeerDeviceId)} has an IP link - the BLE link is closed");
            conn.Close();
            return;
        }
        bool deferred = precedence == Precedence.Defer;
        bool parked = precedence == Precedence.Standby;
        if (parked) Park(conn);
        else if (!deferred) connectionsByDeviceId[conn.PeerDeviceId] = conn;
        bleClock.Connected(conn.PeerDeviceId);
        if (!parked)
        {
            Console.WriteLine(deferred
                ? $"[conn] connecting again: {DeviceLabel.ShortId(conn.PeerDeviceId)} - the live connection stays until the new one proves itself"
                : $"[conn] connected: {DeviceLabel.ShortId(conn.PeerDeviceId)} ({connectionsByDeviceId.Count} total)");
        }
        try
        {
            // A parked standby carries none of this until it is promoted.
            if (!parked)
            {
                SendHistory(conn);
                RequestMissingFiles(conn);
            }
        }
        catch (Exception ex)
        {
            // Must not stop the rest of this setup: the connection is already
            // in the map, and without its Disconnected handler and Listen()
            // below it would sit there dead but "connected" forever, and
            // nothing would ever redial this peer.
            Console.WriteLine($"[conn] couldn't send history or file requests to {DeviceLabel.ShortId(conn.PeerDeviceId)}: {ex.Message}");
        }
        // (Errors in handling a message are caught and logged there.)
        conn.MessageHandler = message => HandleMessageUtf8(message, conn);
        // Its handshake's name is stored only now, and off the read loop.
        conn.SessionProven += () =>
        {
            if (deferred) TakeOver(conn, previous!);
            _ = Task.Run(() =>
            {
                DropFloorIfUpdated(conn);
                RememberProvenName(conn);
                if (!IsParked(conn)) BleKeysProven(conn);
                if (provenAddress != null) RememberProvenAddress(conn, provenAddress);
            });
            NotifyDevicesChanged(); // waiting becomes connected
        };
        conn.Tick += () => AbandonStalledTransfersFrom(conn);
        conn.Disconnected += () =>
        {
            headMarks.Closed(conn, Environment.TickCount64);
            // Identity-checked removal, NOT TryRemove(key). When both ends
            // dial each other at once, the second connection replaces the
            // first in this map; removing by key alone meant the first
            // one's eventual teardown evicted the SECOND, live connection.
            // Both sides then believed they were disconnected and redialled,
            // which is the connect/disconnect flapping in the console and
            // why the clipboard stopped flowing - the map sat empty even
            // though a healthy socket existed. This overload only removes
            // the entry if it still points at this exact connection.
            bool removed = connectionsByDeviceId.TryRemove(
                new KeyValuePair<string, PeerConnection>(conn.PeerDeviceId, conn));
            bool wasDraining = EndDraining(conn);
            bool tellIpLost = TellsIpLost(conn);
            if (removed && !PromoteDrained(conn, tellIpLost))
            {
                Console.WriteLine($"[conn] disconnected: {DeviceLabel.ShortId(conn.PeerDeviceId)} ({connectionsByDeviceId.Count} total)");
                bleClock.Disconnected(conn.PeerDeviceId, DateTime.UtcNow);
                NotifyDevicesChanged();
            }
            else if (wasDraining)
            {
                Console.WriteLine($"[ble] the standby BLE link to {DeviceLabel.ShortId(conn.PeerDeviceId)} closed");
            }
            else
            {
                Console.WriteLine($"[conn] stale link closed for {DeviceLabel.ShortId(conn.PeerDeviceId)}; live connection kept ({connectionsByDeviceId.Count} total)");
            }
            transportIcon.Forget(conn);
            ReleaseLinkWork(conn);
        };
        _ = conn.Listen();
        if (previous != null && previous != conn && !deferred && !parked)
        {
            // A second connection to this same peer just replaced the first
            // one in the map (duplicate connections happen when a
            // beacon-triggered dial races one already in flight - see the
            // connectingTo guard around the discovery handler and the
            // off-LAN reconnect loop). Without this, `previous` was
            // left alive as an orphan: its own Listen() loop and heartbeat
            // timer kept running even though nothing sent on it anymore,
            // and this device's own map already points at the new
            // connection - but the peer on the other end of that orphaned
            // socket has no idea it's been superseded, and may still
            // consider IT the canonical connection. That split-brain (each
            // side treating a different one of the duplicate sockets as
            // "the" connection) is what actually produced "Devices tab
            // shows not connected, but sync still works" on the HarmonyOS
            // side (the orphan was still relaying data) and connections
            // appearing to drop later (whichever side's orphan eventually
            // noticed the other end had stopped using it). Closing it here
            // immediately - instead of waiting for its own heartbeat to
            // eventually notice - means there is only ever one live socket
            // per peer, on both ends.
            Retire(previous, conn);
        }
        NotifyDevicesChanged();
        if (stopping.IsCancellationRequested)
        {
            // Registered while Stop() was closing every connection - it may
            // have missed this one, which would then stay open (heartbeat
            // and all) with nothing running here.
            conn.Close();
        }
    }

    // conn proved its session while previous, the connection it was to
    // replace, was still in use (see RegisterConnection): it takes over now,
    // and previous is closed. If previous has gone meanwhile, conn just takes
    // its place; if another connection took it, conn was superseded and goes.
    private void TakeOver(PeerConnection conn, PeerConnection previous)
    {
        if (connectionsByDeviceId.TryUpdate(conn.PeerDeviceId, conn, previous) || connectionsByDeviceId.TryAdd(conn.PeerDeviceId, conn))
        {
            Console.WriteLine($"[conn] connected: {DeviceLabel.ShortId(conn.PeerDeviceId)} ({connectionsByDeviceId.Count} total)");
            Retire(previous, conn);
        }
        else
        {
            conn.Close();
        }
    }

    // A trusted device's address, learned from a connection once it proved
    // its session (see HandleNewConnection).
    private void RememberProvenAddress(PeerConnection conn, string address)
    {
        try
        {
            if (trustStore.IsTrusted(conn.PeerDeviceId)) trustStore.Trust(conn.PeerDeviceId, address);
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[conn] couldn't store the address of {DeviceLabel.ShortId(conn.PeerDeviceId)}: {ex.GetType().Name}: {ex.Message}");
        }
    }

    // Single funnel for every freshly-created PeerConnection, whichever of
    // the several places created it. An already-trusted peer is registered
    // immediately like always; one newly trusted via a matching passphrase
    // proof (NewlyTrustedViaPassphrase - see PeerConnection.CreateAsync) is
    // persisted to the trust store first, then registered the same way; a
    // genuine pairing candidate is parked as the pending candidate instead
    // (PairingRequested), for AcceptPairing/RejectPairing to resolve. Never
    // auto-trusted just because a connection formed on its own.
    //
    // Nothing here stores the handshake's name, though every connection path
    // (ConnectToPeer, AcceptConnection, PairByAddress) ends up here: a
    // replayed handshake gets this far too. It's stored once the connection
    // proves its session - see RememberProvenName.
    //
    // inbound: the connection was dialled in (AcceptConnection). Only those
    // are turned away while this PC is hidden; what the user starts from here
    // never is.
    private PairOutcome HandleNewConnection(PeerConnection conn, string? address, bool inbound = false)
    {
        if (stopping.IsCancellationRequested)
        {
            conn.Close(); // finished connecting after Stop()
            return PairOutcome.NotRunning;
        }
        if (conn.PeerDeviceId == ownId)
        {
            // CreateAsync already refuses our own handshake (see its
            // answeredAsSelf); this device is never trusted, nor a pairing
            // request with itself, whatever gets here.
            conn.Close();
            return PairOutcome.ThisDevice;
        }
        if (blockStore.IsBlocked(conn.PeerDeviceId))
        {
            // Blocked after the handshake began and before it got here:
            // refused, however it got this far.
            conn.Close();
            return PairOutcome.Blocked;
        }
        if (conn.WasAlreadyTrusted)
        {
            if (conn.NewlyTrustedViaPassphrase)
            {
                Console.WriteLine($"Auto-pairing {conn.PeerDeviceId} — matching passphrase proof in handshake");
                // Without its name: the proof vouches for the id, not for the
                // name beside it. Listen() hasn't started yet, so this record
                // exists before anything can prove the session.
                trustStore.Trust(conn.PeerDeviceId, address);
            }
            else if (address != null)
            {
                // Already trusted, but now we know a real address for this
                // peer (e.g. captured off an incoming connection whose
                // remote endpoint we just read, or a fresh dial) - back-fill
                // it. Trust() upserts the address on an existing entry, so
                // this is what actually fixes a trust record that was
                // written back when the accept loop didn't capture an
                // address at all (an old bug - it always passed null),
                // instead of leaving it permanently stuck with no address
                // to reconnect off-LAN with. (Trust() keeps the stored name.)
                // Once the connection proves its session, though: a replayed
                // handshake from anywhere got this far too, and its address
                // replaced the device's real (Tailscale) one.
                RegisterConnection(conn, provenAddress: address);
                return PairOutcome.Connected;
            }
            RegisterConnection(conn);
            return conn.NewlyTrustedViaPassphrase ? PairOutcome.PairedByPasscode : PairOutcome.Connected;
        }
        if (inbound && !VisibleToStrangers())
        {
            // Hidden since its handshake began (CreateAsync refuses one that
            // starts while hidden). Closed without "unpair": if it is the
            // user's own new device, its trust in this PC stays, and the
            // pairing can finish once this PC can be found.
            Console.WriteLine($"[pair] request from {DeviceLabel.ShortId(conn.PeerDeviceId)} dropped - this PC is hidden");
            conn.Close();
            return PairOutcome.Busy;
        }
        if (requestQuiet.IsQuiet(conn.PeerDeviceId, out bool wasRemoved))
        {
            // Ignored, or removed, a little while ago: no new prompt for it (see
            // RequestQuiet). One that was removed is told so again - it may not have
            // heard the first time.
            Console.WriteLine($"[pair] request from {DeviceLabel.ShortId(conn.PeerDeviceId)} held back - it was ignored or removed a while ago");
            if (wasRemoved)
            {
                // Told once: after that a request from it - the user trusting this PC from
                // there - is a real one.
                requestQuiet.Release(conn.PeerDeviceId);
                SendUnpairAndClose(conn);
            }
            else
            {
                conn.Close();
            }
            return PairOutcome.Busy;
        }
        if (!pairingState.TrySetPending(conn, address))
        {
            conn.Close(); // already have a candidate awaiting a decision
            return PairOutcome.Busy;
        }
        if (stopping.IsCancellationRequested)
        {
            // Parked just as Stop() abandoned the pending request - it may
            // have missed this one.
            pairingState.TakePending()?.conn.Close();
            return PairOutcome.NotRunning;
        }
        if (inbound && !VisibleToStrangers())
        {
            // Turned hidden after the check above and before the park: its
            // OnVisibilityChanged may have found nothing to drop. Asked again
            // now it is parked, one of the two always catches it - the mode
            // or pairing view changes before OnVisibilityChanged takes the
            // pending request. Closed without "unpair", as above.
            Console.WriteLine($"[pair] request from {DeviceLabel.ShortId(conn.PeerDeviceId)} dropped - this PC turned hidden");
            pairingState.TakePendingIf(conn)?.conn.Close();
            return PairOutcome.Busy;
        }
        Console.WriteLine($"[pair] pairing request from {DeviceLabel.ShortId(conn.PeerDeviceId)} ({address ?? "unknown address"}) - waiting for Trust/Ignore");
        Raise(PairingRequested, new PendingPairing(conn.PeerDeviceId, NameOfCandidate(conn), address), nameof(PairingRequested));
        _ = IgnoreWhenUnanswered(conn);
        return PairOutcome.Pending;
    }

    // How long a pairing request waits for an answer. A request can now come
    // from any device on the network at any time, and only one is held at once
    // (a second is turned away while it waits), so without this one unanswered
    // request would keep every later one out - a stranger's, or the user's own
    // new device's - until somebody opened the app and dealt with it. The
    // notification the app posts for it times out at the same moment.
    private static readonly TimeSpan PairingRequestTtl = TimeSpan.FromMinutes(3);

    // How often a waiting request checks that its device is still on the line.
    private static readonly TimeSpan PendingHangUpCheck = TimeSpan.FromSeconds(1);

    // Ignores conn's request if it is still the one waiting when the time is
    // up (TakePendingIf: the timer of a request that was answered long ago
    // must not take the slot of the next one) - or sooner, once its device
    // hangs up: a device that dialled this PC on its own and found it isn't
    // trusted closes at once, and its request must not stay on screen.
    private async Task IgnoreWhenUnanswered(PeerConnection conn)
    {
        DateTime deadline = DateTime.UtcNow + PairingRequestTtl;
        bool hungUp = false;
        try
        {
            while (pairingState.IsPending(conn) && DateTime.UtcNow < deadline && !(hungUp = conn.PeerHungUp()))
            {
                await Task.Delay(PendingHangUpCheck, stopping.Token);
            }
        }
        catch (OperationCanceledException)
        {
            return; // stopping: Stop() abandons it
        }
        var taken = pairingState.TakePendingIf(conn);
        if (taken == null) return;
        Console.WriteLine(hungUp
            ? $"[pair] {DeviceLabel.ShortId(conn.PeerDeviceId)} hung up before its request was answered - dropped it"
            : $"[pair] the request from {DeviceLabel.ShortId(conn.PeerDeviceId)} went unanswered and was ignored");
        conn.Close(); // not quiet: nobody refused it, and a later request is a fresh one
        RaisePairingResolved(conn.PeerDeviceId, PairingDecision.Abandoned);
    }

    // Handshake name first; an older peer's may only be in its beacon.
    private string? NameOfCandidate(PeerConnection conn) =>
        conn.PeerDeviceName ?? (seenPeers.TryGetValue(conn.PeerDeviceId, out var seen) ? seen.Name : null);

    // Stores conn's handshake name once its session is proven - the first
    // line from the peer decrypted, and wasn't one of ours echoed back
    // (PeerConnection.SessionProven) - and never before: the handshake
    // signature covers only the ephemeral key, so a captured handshake of a
    // trusted device replays under any DeviceName, but a replayer can't send
    // a line of its own that decrypts. This picks up a trusted
    // peer's rename, and fills in the name a new pairing (accepted, or by
    // passcode) was stored without. The first line is normally the peer's
    // history batch, sent as soon as it registers the connection - else its
    // first heartbeat. Never adds a device (UpdateName skips untrusted ids).
    private void RememberProvenName(PeerConnection conn)
    {
        try
        {
            if (trustStore.UpdateName(conn.PeerDeviceId, conn.PeerDeviceName))
            {
                NotifyDevicesChanged();
            }
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[conn] couldn't store the name of {DeviceLabel.ShortId(conn.PeerDeviceId)}: {ex.GetType().Name}: {ex.Message}");
        }
    }

    // Dials out to a peer at a known address and wires it up exactly the same
    // way regardless of how that address was found — LAN discovery or a
    // cached off-LAN (Tailscale) address from the trust store. Only ever
    // used for peers we already expect to be trusted, and only for dials this
    // PC makes on its own (the beacon dial and the off-LAN reconnect loop):
    // whatever answers is kept only if it is trusted (AutoDialAnswer), never
    // made a pairing request. PairByAddress below is the counterpart for a
    // genuinely new, not-yet-identified pairing target the user dials.
    private async Task ConnectToPeer(string peerDeviceId, string address, int port, CancellationToken cancellationToken = default)
    {
        if (ipLinks.Refuses(peerDeviceId, "outgoing")) return;
        TcpClient client = new TcpClient();
        await client.ConnectAsync(address, port, cancellationToken);
        EnableKeepAlive(client);

        PeerConnection? conn;
        bool answeredAsSelf = false;
        try
        {
            // The token above only covers connecting. Without a timeout here
            // too, a peer that accepts TCP but never answers (a frozen app
            // whose OS still holds the socket open) stalled the off-LAN
            // reconnect loop's Task.WhenAll - so no other peer was retried -
            // and kept this peer reserved in connectingTo, blocking beacon
            // dials to it as well.
            using var timeout = new CancellationTokenSource(HandshakeTimeout);
            conn = await PeerConnection.CreateAsync(client, identity, trustStore, passphraseKeyStore, deviceName.Current,
                    answeredAsSelf: () => answeredAsSelf = true, isBlocked: RefusesOverIp("outgoing"), protocol: options.Protocol, caps: options.Caps,
                    cancellationToken: timeout.Token);
        }
        catch
        {
            client.Close();
            throw;
        }
        if (conn == null)
        {
            client.Close();
            // This PC answered (see CreateAsync's answeredAsSelf). If that's
            // the address stored for the peer - what the off-LAN loop dials -
            // it's this PC's own now (DHCP gave the peer's old address to
            // this PC, say, or the peer came in through a loopback forward,
            // stored as 127.0.0.1): kept, it'd be dialled, a handshake with
            // itself, every 30 s for good. Only the stored address, though:
            // a beacon comes from wherever its sender likes, under any id,
            // so a reflector answering at its address mustn't wipe the
            // peer's real one.
            if (answeredAsSelf && trustStore.ForgetAddress(peerDeviceId, address))
            {
                Console.WriteLine($"[conn] {address}, stored for {DeviceLabel.ShortId(peerDeviceId)}, is this PC's own - cleared it");
                NotifyDevicesChanged();
            }
            throw new IOException(answeredAsSelf ? $"{address} is this PC" : "Handshake failed, or peer is not trusted");
        }
        if (conn.PeerDeviceId != peerDeviceId)
        {
            // The address we had for peerDeviceId now belongs to a different
            // device - typically the same phone after a reinstall gave it a
            // new identity but kept its IP, leaving the old identity in the
            // trust store with that address. This used to close the
            // connection, but the other end had already completed the same
            // handshake and registered it, so every 30s this off-LAN loop
            // knocked out the phone's live connection (its map entry was
            // evicted while the real link kept syncing - "Devices shows not
            // connected but sync works"), or with the newer replace-on-
            // register logic, dropped the live link outright.
            //
            // Trust is decided by CreateAsync for the identity that actually
            // answered, so it's safe to treat this as a connection to THAT
            // device. The stale entry keeps its trust (and its name) but loses
            // the address, so it's never dialled here again (it's re-learned
            // if that device really does come back) - only when that address
            // is the one stored for it, though, as for answeredAsSelf above: a
            // beacon carries any id from any sender, and a spoofed one used to
            // wipe a trusted device's real (Tailscale) address this way.
            if (trustStore.ForgetAddress(peerDeviceId, address))
            {
                Console.WriteLine($"[conn] {address} answered as {DeviceLabel.ShortId(conn.PeerDeviceId)}, not {DeviceLabel.ShortId(peerDeviceId)} - cleared that stale address");
            }
            else
            {
                Console.WriteLine($"[conn] {address} answered as {DeviceLabel.ShortId(conn.PeerDeviceId)}, not {DeviceLabel.ShortId(peerDeviceId)} - not its stored address, kept that");
            }
        }
        // Asked before HandleNewConnection, which stores a passphrase trust:
        // an answer nobody asked to pair with mustn't pair, by prompt or proof.
        // Uses the handshake's own view of trust, as HandleNewConnection does:
        // trust granted to the same id mid-handshake (the user tapping Trust on
        // its inbound request) would otherwise send this answer down the
        // pending-request branch. The live check keeps a just-untrusted one out.
        bool answeredTrusted = conn.WasAlreadyTrusted
            && !conn.NewlyTrustedViaPassphrase
            && trustStore.IsTrusted(conn.PeerDeviceId);
        if (AutoDialAnswers.Classify(peerDeviceId, conn.PeerDeviceId, answeredTrusted) == AutoDialAnswer.Drop)
        {
            Console.WriteLine($"[conn] {address} answered as {DeviceLabel.ShortId(conn.PeerDeviceId)}, which isn't trusted - closed, no pairing request");
            conn.Close();
            return;
        }

        HandleNewConnection(conn, address);
    }

    // Long enough for a first packet over a cold Tailscale relay (DERP), short
    // enough that a peer which connects and never sends its handshake doesn't
    // hold a socket open indefinitely.
    private static readonly TimeSpan HandshakeTimeout = TimeSpan.FromSeconds(15);

    // Incoming connections still in their handshake: anything on the network
    // can open them, so past this many more are turned away at once.
    private const int MaxHandshakesInFlight = 32;
    private int handshakesInFlight;

    // One incoming connection, from the TCP accept loop. Everything is
    // caught here: nothing a single peer does may take the listener down.
    private async Task AcceptConnection(TcpClient client)
    {
        string? remoteAddress = null;
        if (Interlocked.Increment(ref handshakesInFlight) > MaxHandshakesInFlight)
        {
            Interlocked.Decrement(ref handshakesInFlight);
            Console.WriteLine($"[listen] {MaxHandshakesInFlight} handshakes already under way - turned a connection away");
            client.Close();
            return;
        }
        try
        {
            EnableKeepAlive(client);
            // Without capturing this, a device that only ever DIALED OUT
            // to pair (rather than being dialed) would never learn an
            // address for whoever just connected to it - meaning it could
            // never later reconnect off-LAN on its own (see the off-LAN
            // reconnect loop), only ever be reconnected TO.
            remoteAddress = (client.Client.RemoteEndPoint as IPEndPoint)?.Address.ToString();
            // Simulated IP loss (debug): a covered device's dial ends before
            // either side has a handshake, so it never takes the link.
            if (IpLossCoversAddress(remoteAddress))
            {
                client.Close();
                return;
            }

            using var timeout = new CancellationTokenSource(HandshakeTimeout);
            var conn = await PeerConnection.CreateAsync(client, identity, trustStore, passphraseKeyStore, deviceName.Current,
                    isBlocked: RefusesOverIp("incoming"), protocol: options.Protocol, caps: options.Caps, cancellationToken: timeout.Token,
                    acceptsStrangers: VisibleToStrangers);
            if (conn == null)
            {
                // handshake failed - it disconnected, sent a bad handshake, is
                // blocked, or is a stranger while this PC is hidden - refuse at
                // the connection level, not just per-message
                Console.WriteLine($"[listen] handshake from {remoteAddress} rejected or incomplete (blocked, a stranger while hidden, or it disconnected / sent a bad handshake)");
                client.Close();
                return;
            }
            HandleNewConnection(conn, remoteAddress, inbound: true);
        }
        catch (OperationCanceledException)
        {
            Console.WriteLine($"[listen] connection from {remoteAddress ?? "unknown"} sent no handshake in {HandshakeTimeout.TotalSeconds:0} s - dropped");
            client.Close();
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[listen] connection from {remoteAddress ?? "unknown"} dropped during handshake: {ex.GetType().Name}: {ex.Message}");
            client.Close();
        }
        finally
        {
            Interlocked.Decrement(ref handshakesInFlight);
        }
    }

    // Counterpart to ConnectToPeer for a genuinely new pairing target - the
    // peer's identity isn't known in advance (that's what the handshake is
    // for), so there's no id to validate against. Used by PairByAddressAsync.
    // A candidate counts as reached too (Pending) - the accept/reject decision
    // happens separately, via HandleNewConnection.
    private async Task<PairOutcome> PairByAddress(string address, int port)
    {
        TcpClient client = new TcpClient();
        try
        {
            await client.ConnectAsync(address, port);
            EnableKeepAlive(client);
            // Same reason as ConnectToPeer's timeout.
            bool answeredAsSelf = false;
            using var timeout = new CancellationTokenSource(HandshakeTimeout);
            var conn = await PeerConnection.CreateAsync(client, identity, trustStore, passphraseKeyStore, deviceName.Current,
                    answeredAsSelf: () => answeredAsSelf = true, isBlocked: RefusesOverIp("pairing"), protocol: options.Protocol, caps: options.Caps,
                    cancellationToken: timeout.Token);
            if (conn == null)
            {
                client.Close();
                // answeredAsSelf: the address is one of this PC's own.
                return answeredAsSelf ? PairOutcome.ThisDevice : PairOutcome.Refused;
            }
            return HandleNewConnection(conn, address);
        }
        catch (Exception)
        {
            client.Close();
            return PairOutcome.Unreachable; // not reachable right now
        }
    }

    // An untrusted device drops off GetDevices once it's been this long
    // without a beacon (they come every 2s); trusted ones are always listed.
    private static readonly TimeSpan DiscoveredListingWindow = TimeSpan.FromSeconds(30);

    // Beacons are unauthenticated UDP, so anyone on the LAN can make up
    // device ids. Past this many remembered devices, untrusted ones that have
    // gone quiet are forgotten, and a new untrusted one isn't recorded until
    // there's room again - rather than growing without bound.
    private const int MaxSeenPeers = 256;

    // Records one beacon in seenPeers, keeping the last known name when this
    // beacon carries none.
    private void RememberBeacon(string deviceId, SeenPeer beacon)
    {
        if (!seenPeers.ContainsKey(deviceId) && seenPeers.Count >= MaxSeenPeers && !trustStore.IsTrusted(deviceId))
        {
            DateTime cutoff = DateTime.UtcNow - DiscoveredListingWindow;
            foreach (var (id, seen) in seenPeers)
            {
                if (seen.LastSeenUtc < cutoff && !trustStore.IsTrusted(id)) seenPeers.TryRemove(id, out _);
            }
            if (seenPeers.Count >= MaxSeenPeers) return;
        }
        seenPeers.AddOrUpdate(deviceId, beacon, (_, previous) => beacon with { Name = beacon.Name ?? previous.Name });
    }

    // Backs GetDevices - see DeviceListing for the shape and the
    // (deliberately stable) order.
    private List<DeviceListing> ListDevices()
    {
        var rows = new List<DeviceListing>();
        var trusted = trustStore.GetAllTrustedDevices().ToDictionary(device => device.PublicKey);
        DateTime now = DateTime.UtcNow;
        foreach (var device in trusted.Values)
        {
            seenPeers.TryGetValue(device.PublicKey, out var seen);
            connectionsByDeviceId.TryGetValue(device.PublicKey, out var conn);
            rows.Add(new DeviceListing(
                device.PublicKey,
                // The live connection's handshake name only until a stored
                // one exists (e.g. just paired, session not yet proven).
                device.Name ?? conn?.PeerDeviceName ?? seen?.Name,
                Trusted: true,
                // Linked is not connected: a device that is trusted here and was dialled
                // may not have accepted yet (Waiting) - nothing is exchanged until it has.
                Connected: conn != null && conn.IsSessionProven,
                DistinctAddresses(seen?.LanAddress, seen?.AdvertisedAddress, device.Address),
                Blocked: false,
                ConnectedAddress: conn?.RemoteAddress ?? (conn != null && !OverBle(conn) ? seen?.LanAddress : null),
                Waiting: conn != null && !conn.IsSessionProven,
                OverBluetooth: conn != null && (OverBle(conn) || transportIcon.ShowsBle(conn, now))));
        }
        // Blocked devices are listed even when silent: that is where they get
        // unblocked. A blocked device is never also a trusted one.
        var blockedList = blockStore.GetAll();
        foreach (var device in blockedList)
        {
            if (trusted.ContainsKey(device.PublicKey)) continue;
            seenPeers.TryGetValue(device.PublicKey, out var seen);
            rows.Add(new DeviceListing(device.PublicKey, device.Name ?? seen?.Name, Trusted: false, Connected: false,
                DistinctAddresses(seen?.LanAddress, seen?.AdvertisedAddress),
                Blocked: true, ConnectedAddress: null));
        }
        foreach (var (id, seen) in seenPeers)
        {
            if (trusted.ContainsKey(id) || now - seen.LastSeenUtc > DiscoveredListingWindow) continue;
            if (blockedList.Any(device => device.PublicKey == id)) continue; // its blocked row is above
            rows.Add(new DeviceListing(id, seen.Name, Trusted: false, Connected: false,
                DistinctAddresses(seen.LanAddress, seen.AdvertisedAddress)));
        }
        return rows
            .OrderBy(row => row.Blocked ? 1 : 0)
            .ThenBy(row => row.Trusted ? 0 : 1)
            .ThenBy(row => row.Name == null ? 1 : 0)
            .ThenBy(row => row.Name, StringComparer.OrdinalIgnoreCase)
            .ThenBy(row => row.PublicKey, StringComparer.Ordinal)
            .ToList();
    }

    private static List<string> DistinctAddresses(params string?[] candidates) =>
        candidates.Where(address => !string.IsNullOrWhiteSpace(address)).Select(address => address!).Distinct().ToList();
}
