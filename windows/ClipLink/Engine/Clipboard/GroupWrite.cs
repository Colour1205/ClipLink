using System.Security.Cryptography;
using System.Text.Json;
using ClipboardDaemon.Storage;

namespace ClipboardDaemon.Clipboard;

// What one write of a received batch (see ReceivedBatches) puts on the
// clipboard: every file and picture as a file, in Index order (Paths), and
// every text joined with CRLF (Text, null when there is none). Prints are each
// member's print and the joined text's, so reading any of it back, or copying
// it again, is an echo rather than a new copy. Pictures go on as files only:
// one bitmap would paste only one of them. ImageFiles: the pictures' saved
// files among Paths, which "Clear synced history" must keep while they are on
// the clipboard (see ClipboardSync.ImageFilesOnClipboard). Held: the prints
// of what one received item would have to be to equal the whole write (see
// LastWrite.Holds) - the joined text when there are only texts, the file's
// when one file is all, none otherwise: one file of several is not what the
// clipboard holds.
public sealed record GroupWrite(IReadOnlyList<string> Paths, string? Text, IReadOnlyList<string> Prints, IReadOnlyList<string> ImageFiles, IReadOnlyList<string> Held)
{
    public const string TextSeparator = "\r\n";

    // The slow part, before the clipboard is touched: saves each picture and
    // copies each file into ReceivedFiles. A member that can't be put on (a
    // picture that isn't Base64, a file whose bytes aren't here) is left out.
    // Null when nothing is left. fromElsewhere: as for ReceivedFiles.SaveFile.
    public static GroupWrite? Prepare(IReadOnlyList<ClipboardEntry> members, FileStore fileStore, string label, bool fromElsewhere)
    {
        var paths = new List<string>();
        var imageFiles = new List<string>();
        var texts = new List<string>();
        var prints = new List<string>();
        var fileHashes = new List<string>();
        foreach (var member in members)
        {
            switch (member.Type)
            {
                case "text":
                    texts.Add(member.Content);
                    prints.Add(ContentPrint.Text(member.Content));
                    break;
                case "image" when ImageBytes(member.Content) is byte[] bytes && ReceivedFiles.SaveImage(bytes, label) is string imageFile:
                    paths.Add(imageFile);
                    imageFiles.Add(imageFile);
                    prints.Add(ContentPrint.Image(bytes));
                    prints.Add(ContentPrint.File(Convert.ToHexString(SHA256.HashData(bytes))));
                    break;
                case "file" when FileOf(member.Content) is FilePayload payload && fileStore.Exists(payload.FileHash):
                    paths.Add(ReceivedFiles.SaveFile(fileStore.GetPath(payload.FileHash), payload.FileName, payload.FileHash, fromElsewhere));
                    prints.Add(ContentPrint.File(payload.FileHash));
                    fileHashes.Add(payload.FileHash);
                    break;
                default:
                    Console.WriteLine($"[clip] a {member.Type} item of a batch can't be put on the clipboard - left out");
                    break;
            }
        }
        string? text = texts.Count > 0 ? string.Join(TextSeparator, texts) : null;
        if (text != null && texts.Count > 1) prints.Add(ContentPrint.Text(text));
        if (paths.Count == 0 && text == null) return null;
        return new GroupWrite(paths, text, prints, imageFiles, HeldPrints(paths.Count, text, fileHashes));
    }

    private static IReadOnlyList<string> HeldPrints(int pathCount, string? text, IReadOnlyList<string> fileHashes)
    {
        if (pathCount == 0 && text != null) return new[] { ContentPrint.Text(text) };
        if (pathCount == 1 && text == null && fileHashes.Count == 1) return new[] { ContentPrint.File(fileHashes[0]) };
        return Array.Empty<string>();
    }

    private static byte[]? ImageBytes(string content)
    {
        try { return Convert.FromBase64String(content); }
        catch (FormatException) { return null; }
    }

    private static FilePayload? FileOf(string content)
    {
        try { return JsonSerializer.Deserialize<FilePayload>(content); }
        catch (JsonException) { return null; }
    }
}
