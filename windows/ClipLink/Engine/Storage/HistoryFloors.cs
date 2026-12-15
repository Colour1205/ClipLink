using System.Text.Json;

namespace ClipboardDaemon.Storage;

// Each legacy-25 peer's floor (see PeerSync): the newest time, in Unix
// milliseconds, among the entries removed here because that peer deleted
// them. Heads to that peer list nothing at or before it. Kept beside the trust
// store, so a restart doesn't bring the cleared items back either. A peer's
// floor goes when it connects naming "history-100" (it has updated) or is
// removed.
public sealed class HistoryFloors
{
    private readonly Dictionary<string, long> floors = new(StringComparer.Ordinal);
    private readonly string path;
    // Written from connection read loops and the app, each on its own thread.
    private readonly object gate = new();

    // The store for this label, in the folder the trust store is in.
    public static HistoryFloors ForLabel(string label) =>
        new(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "ClipboardDaemon", $"historyfloors{label}.json"));

    public HistoryFloors(string filePath)
    {
        path = filePath;
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        // Read the way the other stores are (see SafeFile). One that can't be
        // read starts empty: a lost floor only lets cleared items come back.
        var saved = SafeFile.Read(path,
            json => JsonSerializer.Deserialize<Dictionary<string, long>>(json) ?? new Dictionary<string, long>(),
            "the history floors");
        if (saved == null) return;
        foreach (var (peer, floor) in saved)
        {
            if (!string.IsNullOrEmpty(peer)) floors[peer] = floor;
        }
    }

    public long? Get(string peer)
    {
        lock (gate) { return floors.TryGetValue(peer, out long floor) ? floor : null; }
    }

    // Raises peer's floor to at least floor. Written only when it changed;
    // returns whether it did.
    public bool Raise(string peer, long floor)
    {
        lock (gate)
        {
            if (floors.TryGetValue(peer, out long current) && current >= floor) return false;
            floors[peer] = floor;
            Save();
            return true;
        }
    }

    // Forgets peer's floor. Written only when it had one; returns whether it did.
    public bool Drop(string peer)
    {
        lock (gate)
        {
            if (!floors.Remove(peer)) return false;
            Save();
            return true;
        }
    }

    private void Save()
    {
        try
        {
            SafeFile.Write(path, JsonSerializer.Serialize(floors));
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            Console.WriteLine($"[sync] couldn't save the history floors: {ex.Message}");
        }
    }
}
