// Test double for windows/ClipLink/Engine/Clipboard/ClipboardSync.cs (WinForms is
// Windows-only). Same public surface and the same echo-suppression rules
// (UPPERCASE SHA-256; files hashed as the UTF-8 of their FileHash), but a
// "copy" arrives as a stdin command and every clipboard write is printed:
//   stdin : copytext <base64 utf8> | copyimage <path> | copyfile <path>
//   stdout: APPLY-GROUP <count> (a batch, its members follow) | APPLY text <base64 utf8> | APPLY image <SHA256> <len> | APPLY file <name> <FileHash> <SHA256 of stored bytes>
namespace ClipboardDaemon.Clipboard;

using System.Security.Cryptography;
using System.Text;
using ClipboardDaemon.Storage;

public class ClipboardSync
{
    private readonly FileStore fileStore;
    private string? _lastKnownHash;

    public event Action<(string content, string type, string? sourceFilePath, string? name)>? ClipboardChanged;
    // (The real watcher's file selections; a copied file here goes through ClipboardChanged.)
#pragma warning disable CS0067
    public event Action<IReadOnlyList<(string content, string path)>>? FilesCopied;
#pragma warning restore CS0067

    // The real watcher's sequence number and what-ClipLink-wrote check: nothing
    // is ever written behind the engine's back here, and the echo rules are
    // the ones above, so a received item is always applied.
    public uint Sequence => 0;
    public bool Holds(string? print) => false;
    // Only ClipLink's own writes move it on (copies here aren't sequenced).
    private long _queued;
    public ClipboardMark Mark => new(0, Interlocked.Read(ref _queued));
    public bool ChangedSince(ClipboardMark mark) => Interlocked.Read(ref _queued) != mark.Queued;

    public ClipboardSync(FileStore fileStore, string label)
    {
        this.fileStore = fileStore;
    }

    private static string ComputeHash(byte[] data) => Convert.ToHexString(SHA256.HashData(data));

    public void Watch()
    {
        string? line;
        while ((line = Console.In.ReadLine()) != null)
        {
            var parts = line.Split(' ', 2);
            try
            {
                switch (parts[0])
                {
                    case "copytext":
                    {
                        string text = Encoding.UTF8.GetString(Convert.FromBase64String(parts[1]));
                        string hash = ComputeHash(Encoding.UTF8.GetBytes(text));
                        if (hash == _lastKnownHash) { Console.WriteLine("ECHO-SUPPRESSED text"); break; }
                        _lastKnownHash = hash;
                        ClipboardChanged?.Invoke((text, "text", null, null));
                        break;
                    }
                    case "copyimage":
                    {
                        byte[] bytes = File.ReadAllBytes(parts[1]);
                        string hash = ComputeHash(bytes);
                        if (hash == _lastKnownHash) { Console.WriteLine("ECHO-SUPPRESSED image"); break; }
                        _lastKnownHash = hash;
                        ClipboardChanged?.Invoke((Convert.ToBase64String(bytes), "image", null, null));
                        break;
                    }
                    case "copyfile":
                    {
                        var info = new FileInfo(parts[1]);
                        string fileHash;
                        using (var stream = File.OpenRead(info.FullName)) fileHash = Convert.ToHexString(SHA256.HashData(stream));
                        var payload = new FilePayload(info.Name, fileHash, info.Length);
                        string combined = ComputeHash(Encoding.UTF8.GetBytes(fileHash));
                        if (combined == _lastKnownHash) { Console.WriteLine("ECHO-SUPPRESSED file"); break; }
                        _lastKnownHash = combined;
                        ClipboardChanged?.Invoke((System.Text.Json.JsonSerializer.Serialize(payload), "file", info.FullName, null));
                        break;
                    }
                    case "recopy":
                    {
                        // Simulates the real 500 ms poll re-reading what setContent just
                        // wrote: text/file hashes match (suppressed). An image would re-read
                        // as different PNG bytes (GDI+ re-encodes it), but the real engine
                        // never re-reads its own writes at all any more - it records the
                        // clipboard sequence number after each one - so nothing is re-broadcast.
                        Console.WriteLine("RECOPY lastHash=" + _lastKnownHash);
                        break;
                    }
                }
            }
            catch (Exception ex)
            {
                Console.WriteLine("HARNESS-ERROR " + ex.GetType().Name + ": " + ex.Message);
            }
        }
    }

    // The engine stopping. Watch() ends with stdin; the test kills the process.
    public void Stop() { }

    public bool addToQueue(string content, string type = "text", bool fromElsewhere = false, ClipboardMark? unlessChangedSince = null)
    {
        lock (_queueGate)
        {
            if (unlessChangedSince is { } mark && ChangedSince(mark)) return false;
            Interlocked.Increment(ref _queued);
        }
        setContent(content, type);
        return true;
    }

    private readonly object _queueGate = new();

    // A batch (see BatchTag): announced, then each member applied in order.
    //   stdout: APPLY-GROUP <count>, then one APPLY line per member
    public bool addGroupToQueue(IReadOnlyList<ClipboardEntry> members, bool fromElsewhere, ClipboardMark since)
    {
        lock (_queueGate)
        {
            if (ChangedSince(since)) return false;
            Interlocked.Increment(ref _queued);
        }
        Console.WriteLine("APPLY-GROUP " + members.Count);
        foreach (var member in members) setContent(member.Content, member.Type);
        return true;
    }

    // No image is ever saved as a file here, so none is on the clipboard.
    public IReadOnlyList<string> ImageFilesOnClipboard() => Array.Empty<string>();

    public void setContent(string content, string type = "text")
    {
        if (type == "text")
        {
            _lastKnownHash = ComputeHash(Encoding.UTF8.GetBytes(content));
            Console.WriteLine("APPLY text " + Convert.ToBase64String(Encoding.UTF8.GetBytes(content)));
        }
        else if (type == "image")
        {
            byte[] bytes = Convert.FromBase64String(content);
            _lastKnownHash = ComputeHash(bytes);
            Console.WriteLine($"APPLY image {ComputeHash(bytes)} {bytes.Length}");
        }
        else if (type == "file")
        {
            var payload = System.Text.Json.JsonSerializer.Deserialize<FilePayload>(content);
            if (payload == null) return;
            if (!fileStore.Exists(payload.FileHash))
            {
                Console.WriteLine("APPLY-WAITING file " + payload.FileHash);
                return;
            }
            string stored;
            using (var s = File.OpenRead(fileStore.GetPath(payload.FileHash))) stored = Convert.ToHexString(SHA256.HashData(s));
            _lastKnownHash = ComputeHash(Encoding.UTF8.GetBytes(payload.FileHash));
            Console.WriteLine($"APPLY file {payload.FileName} {payload.FileHash} {stored}");
        }
    }
}
