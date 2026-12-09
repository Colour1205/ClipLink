namespace ClipLink;

// Which history item is on this PC's clipboard because ClipLink put it there
// (copied from the tray flyout or the Synced page): marked until something
// newer comes to the top of the history - copied here, or arriving from a
// device, which goes on the clipboard too - or the item is gone. Plain C# on
// purpose (no WinUI), so ClipLink.Tests can link it in.
internal sealed class CurrentClip
{
    private string? newestWhenMarked;

    public string? Key { get; private set; }

    public void Mark(string key, string? newest)
    {
        Key = key;
        newestWhenMarked = newest;
    }

    // The history changed: newest is its top item now, keys all of them.
    // True if the mark went.
    public bool Follow(string? newest, IReadOnlySet<string> keys)
    {
        if (Key == null) return false;
        if (keys.Contains(Key) && newest == newestWhenMarked) return false;
        Key = newestWhenMarked = null;
        return true;
    }
}
