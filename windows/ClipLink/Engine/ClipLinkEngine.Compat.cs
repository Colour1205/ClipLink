using ClipboardDaemon.Networking;
using ClipboardDaemon.Storage;

namespace ClipboardDaemon.Engine;

// What older peers are spared, from what their handshake named (see
// PeerSync): a legacy-25 peer's heads are cut to 25 keys above its floor, and
// a peer without "big-files" is never offered a file over 1 GiB. And what a
// link can carry (see LinkPolicy): a BLE link takes no files and only
// pictures under its cap.
public sealed partial class ClipLinkEngine
{
    // What conn may be sent of this PC's history.
    private PeerSync SyncFor(PeerConnection conn) =>
        new(conn.Legacy25, conn.BigFiles, conn.Legacy25 ? historyFloors.Get(conn.PeerDeviceId) : null, conn.Link);

    // conn deleted these keys (a delete, or its head's tombstones), and their
    // entries are about to be removed here. From a legacy-25 peer that raises
    // its floor, so no head offers it the older items it never had - first,
    // so a head made meanwhile can't offer them either.
    private void NoteDeletingFor(PeerConnection conn, IReadOnlyCollection<string> keys)
    {
        if (!conn.Legacy25 || keys.Count == 0) return;
        var deleting = keys.ToHashSet();
        var removing = historyAccess.GetHistory().Where(entry => deleting.Contains(entry.Key())).ToList();
        if (PeerSync.RaiseFloor(historyFloors.Get(conn.PeerDeviceId), removing) is not { } floor
            || !historyFloors.Raise(conn.PeerDeviceId, floor)) return;
        Console.WriteLine($"[sync] {DeviceLabel.ShortId(conn.PeerDeviceId)} keeps 25 items: its heads now leave out everything up to the items it deleted");
    }

    // A peer that names "history-100" has updated: its floor is no longer
    // needed. Once its session has proven itself, so a replayed handshake
    // can't drop it.
    private void DropFloorIfUpdated(PeerConnection conn)
    {
        if (HandshakeMessage.Has(conn.PeerCaps, HandshakeMessage.HistoryCap) && historyFloors.Drop(conn.PeerDeviceId))
        {
            Console.WriteLine($"[sync] {DeviceLabel.ShortId(conn.PeerDeviceId)} keeps 100 items now: its floor is dropped");
        }
    }

    // Whether the file at filePath may be streamed to conn: not one over
    // 1 GiB (by its entry's signed size, or by the bytes here) to a peer that
    // refuses it - it would throw the bytes away and ask again, over and over.
    // Nor any file over a link that carries none (BLE). Covers the push on
    // copy and a file_request alike.
    private bool MayStream(PeerConnection conn, string filePath, string fileHash)
    {
        if (!conn.Link.CarriesFiles) return false;
        if (conn.BigFiles || !IsBigFile(filePath, fileHash)) return true;
        Console.WriteLine($"[file] not sending {fileHash[..12]}... to {DeviceLabel.ShortId(conn.PeerDeviceId)}: over 1 GiB, which it doesn't take");
        return false;
    }

    private bool IsBigFile(string filePath, string fileHash)
    {
        if (FileSizeOf(fileHash) is { } declared && PeerSync.IsBigFile(declared)) return true;
        try
        {
            return PeerSync.IsBigFile(new FileInfo(filePath).Length);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return false; // (the stream itself fails then, and says why)
        }
    }
}
