// Stands in for windows/ClipLink/Engine/Clipboard/ClipboardSync.cs (a WinForms
// clipboard watcher) in the engine tests: nothing is read from or written to
// the real clipboard. What the engine would put on the clipboard is recorded
// (Applied), and a copy on this PC can be simulated (Copy, CopyFiles). Same
// public surface the engine uses, and the same LastWrite bookkeeping: a write
// records what it wrote, a copy of exactly that is not sent again.
namespace ClipboardDaemon.Clipboard;

using System.Collections.Concurrent;
using ClipboardDaemon.Storage;

public class ClipboardSync
{
    // The double of each engine, by its label.
    public static readonly ConcurrentDictionary<string, ClipboardSync> ByLabel = new();

    private readonly object gate = new();
    private readonly FileStore fileStore;
    private readonly string label;
    private readonly List<(string Content, string Type)> applied = new();
    private readonly List<GroupWrite> groups = new();
    private readonly LastWrite lastWrite = new();
    private uint sequence = 1;
    // As the real watcher: the newest sequence number something else wrote,
    // and the image files ClipLink's last write put on (with its sequence).
    private uint lastForeign = 1;
    // Writes queued (here: made at once) - see ClipboardMark.
    private long queued;
    private IReadOnlyList<string> imageFiles = Array.Empty<string>();
    private uint imageFilesSequence;

    public event Action<(string content, string type, string? sourceFilePath, string? name)>? ClipboardChanged;
    public event Action<IReadOnlyList<(string content, string path)>>? FilesCopied;

    public ClipboardSync(FileStore fileStore, string label)
    {
        this.fileStore = fileStore;
        this.label = label;
        ByLabel[label] = this;
    }

    // Each batch written in one go (prepared as the real watcher does: files
    // saved, texts joined), in order. Each is in Applied too, as type "group".
    public List<GroupWrite> Groups
    {
        get { lock (gate) { return groups.ToList(); } }
    }

    // What was put on the clipboard so far, in order.
    public List<(string Content, string Type)> Applied
    {
        get { lock (gate) { return applied.ToList(); } }
    }

    public uint Sequence
    {
        get { lock (gate) { return sequence; } }
    }

    public bool Holds(string? print) => lastWrite.Holds(print);

    public ClipboardMark Mark
    {
        get { lock (gate) { return new ClipboardMark(sequence, queued); } }
    }

    public bool ChangedSince(ClipboardMark mark)
    {
        lock (gate)
        {
            return queued != mark.Queued
                || (sequence != mark.Sequence && !lastWrite.IsOwnWrite(sequence))
                || (int)(lastForeign - mark.Sequence) > 0;
        }
    }

    public bool addGroupToQueue(IReadOnlyList<ClipboardEntry> members, bool fromElsewhere, ClipboardMark since)
    {
        lock (gate)
        {
            if (ChangedSince(since)) return false;
            queued++;
            var group = GroupWrite.Prepare(members, fileStore, label, fromElsewhere);
            if (group == null) return true;
            groups.Add(group);
            applied.Add((string.Join("|", group.Paths.Append(group.Text ?? "")), "group"));
            sequence++;
            lastWrite.Wrote(group.Prints, sequence, group.Held);
            imageFiles = group.ImageFiles;
            imageFilesSequence = sequence;
            return true;
        }
    }

    public void Watch() { }

    public void Stop() { }

    public bool addToQueue(string content, string type = "text", bool fromElsewhere = false, ClipboardMark? unlessChangedSince = null)
    {
        lock (gate)
        {
            if (unlessChangedSince is { } mark && ChangedSince(mark)) return false;
            queued++;
            applied.Add((content, type));
            sequence++;
            lastWrite.Wrote(new[] { ContentPrint.Of(content, type) }, sequence);
            return true;
        }
    }

    public IReadOnlyList<string> ImageFilesOnClipboard()
    {
        lock (gate) { return sequence == imageFilesSequence ? imageFiles : Array.Empty<string>(); }
    }

    // The user copied this text on this PC. Not sent if it is what ClipLink
    // last wrote or saw, as the real watcher does.
    public void Copy(string text)
    {
        string print = ContentPrint.Text(text);
        bool already;
        lock (gate)
        {
            lastForeign = ++sequence;
            already = lastWrite.Holds(print);
            lastWrite.Classified(new[] { print });
        }
        if (!already) ClipboardChanged?.Invoke((text, "text", null, null));
    }

    // The user copied this picture (PNG bytes) on this PC, with the original
    // name the copy said (or null, as for a screenshot).
    public void CopyImage(byte[] png, string? name)
    {
        string print = ContentPrint.Image(png);
        bool already;
        lock (gate)
        {
            lastForeign = ++sequence;
            already = lastWrite.Holds(print);
            lastWrite.Classified(new[] { print });
        }
        if (!already) ClipboardChanged?.Invoke((Convert.ToBase64String(png), "image", null, name));
    }

    // The user copied these files on this PC (each one's FilePayload JSON and path).
    public void CopyFiles(IReadOnlyList<(string content, string path)> files)
    {
        lock (gate) { lastForeign = ++sequence; }
        FilesCopied?.Invoke(files);
    }

    // Something else was written to the clipboard (another app, the user).
    public void Touch()
    {
        lock (gate) { lastForeign = ++sequence; }
    }
}
