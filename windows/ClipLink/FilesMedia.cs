namespace ClipLink;

// The Synced page's "Files & media" strip: which items it holds. The HarmonyOS
// app's synced/FilesMedia.ets, in C#. Plain C# on purpose (no WinUI), so
// ClipLink.Tests can link this file in and run it.
//
// Pictures and files live in the strip at the top of the page; the cards
// below it are the other items (text, links).
internal static class FilesMedia
{
    // Whether an item of this type goes in the strip rather than among the cards.
    public static bool InStrip(string type) => type is "image" or "file";

    // The list in two, each in the order it came in.
    public static (List<T> Media, List<T> Clips) Split<T>(IReadOnlyList<T> items, Func<T, string> typeOf)
    {
        var media = new List<T>();
        var clips = new List<T>();
        foreach (var item in items) (InStrip(typeOf(item)) ? media : clips).Add(item);
        return (media, clips);
    }

    // The batches that have a picture or a file among `items`. Such a batch's
    // announced size counts the strip's members too, so the cards must not
    // stack on it.
    public static HashSet<string> StripGroupIds<T>(IEnumerable<T> items, Func<T, string> typeOf, Func<T, string?> groupOf)
    {
        var groups = new HashSet<string>(StringComparer.Ordinal);
        foreach (var item in items)
        {
            if (groupOf(item) is { Length: > 0 } group && InStrip(typeOf(item))) groups.Add(group);
        }
        return groups;
    }
}
