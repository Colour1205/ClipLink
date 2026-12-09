namespace ClipLink;

// What something dropped on ClipLink (the Synced page, the tray flyout) is
// sent as, from what the drag offers: files, else a picture, else text or a
// link. DropSender reads the drag and does the sending. Plain C# on purpose
// (no WinUI), so ClipLink.Tests can link it in.
internal static class DropPayload
{
    public enum Kind { Nothing, Files, Picture, Text }

    // A dropped storage item: a file or folder with a path, or one that is
    // only in another app (an attachment, a phone's file: no path).
    public readonly record struct Item(string Name, string? Path, bool IsFile);

    // What the drag offers.
    public readonly record struct Offer(IReadOnlyList<Item>? Items, bool Bitmap, bool Text, bool WebLink)
    {
        public bool HasItems => Items is { Count: > 0 };
    }

    // The files to share: the paths as they are, the path-less files to copy
    // out first (their places in the list), and the path-less folders, which
    // can't be sent.
    public sealed record Files(IReadOnlyList<string> Paths, IReadOnlyList<int> ToCopy, IReadOnlyList<string> Folders);

    public static bool CanTake(Offer offer) => offer.Items != null || offer.Bitmap || offer.Text || offer.WebLink;

    public static Kind Pick(Offer offer)
    {
        if (offer.HasItems && !IsLinkShortcut(offer)) return Kind.Files;
        if (offer.Bitmap) return Kind.Picture;
        if (offer.Text || offer.WebLink) return Kind.Text;
        return Kind.Nothing;
    }

    // A link dragged from a browser also comes as a shortcut file ("Page
    // title.url") that is only in the browser: it goes as the link.
    private static bool IsLinkShortcut(Offer offer) =>
        offer.Items!.All(item => string.IsNullOrEmpty(item.Path) && item.Name.EndsWith(".url", StringComparison.OrdinalIgnoreCase))
        && (offer.WebLink || offer.Text);

    public static Files SplitFiles(IReadOnlyList<Item> items)
    {
        var paths = new List<string>();
        var toCopy = new List<int>();
        var folders = new List<string>();
        for (int i = 0; i < items.Count; i++)
        {
            var item = items[i];
            if (!string.IsNullOrEmpty(item.Path)) paths.Add(item.Path);
            else if (item.IsFile) toCopy.Add(i);
            else folders.Add(item.Name);
        }
        return new Files(paths, toCopy, folders);
    }
}
