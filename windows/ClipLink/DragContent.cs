namespace ClipLink;

// What a Synced item dragged out of ClipLink carries (SyncedPage.DragOut
// puts it in the drag's DataPackage). Drag and drop only, never the
// clipboard. Plain C# on purpose (no WinUI), so ClipLink.Tests can link it in.
[Flags]
internal enum DragContent
{
    None = 0,
    Text = 1,
    WebLink = 2,
    File = 4,
    Bitmap = 8,
}

internal static class DragContents
{
    // text: all of a text or link item's text (null for a picture or a file).
    // A link that is a whole web address goes as a link too. A picture or a
    // file goes as the stored file, once it is here to open (a picture also as
    // a picture, for apps that take pictures and not files); one that hasn't
    // arrived carries nothing.
    public static DragContent For(string? text, bool isLink, bool canOpen, bool showsPicture)
    {
        if (text != null)
        {
            bool web = isLink && Uri.TryCreate(text.Trim(), UriKind.Absolute, out _);
            return DragContent.Text | (web ? DragContent.WebLink : DragContent.None);
        }
        if (!canOpen) return DragContent.None;
        return DragContent.File | (showsPicture ? DragContent.Bitmap : DragContent.None);
    }
}
