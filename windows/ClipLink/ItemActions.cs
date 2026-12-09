namespace ClipLink;

// Copy, Delete and Clear, the same from the Synced page, Settings and the
// tray flyout. Each asks and reports through the feedback it is given.
internal static class ItemActions
{
    // Onto the clipboard, and marked as the clipboard's item. False if it
    // couldn't be (said through feedback).
    public static bool Copy(EngineHost host, HistoryCard card, IItemFeedback feedback)
    {
        if (host.IsFaulted)
        {
            // Its clipboard watcher (which does the copying) isn't running.
            feedback.ToastError("Can't copy right now", "ClipLink isn't running.");
            return false;
        }
        // Through the engine, never straight from here: its clipboard
        // watcher then knows the copy came from ClipLink and doesn't send
        // it back out as something new. (With --no-clipboard it has no
        // watcher, and nothing reaches the clipboard.)
        if (!host.Engine.CopyToClipboard(card.Key))
        {
            feedback.ToastError("Couldn't copy that", card.IsFile ? "The file hasn't arrived on this PC." : "It's no longer in the synced history.");
            return false;
        }
        host.MarkCurrent(card);
        return true;
    }

    // True if it was deleted (the history shows it a moment later).
    public static async Task<bool> DeleteAsync(EngineHost host, HistoryCard card, IItemFeedback feedback)
    {
        bool confirmed = await feedback.ConfirmAsync("Delete this item?",
            "Removes it here and on your paired devices. This can't be undone.",
            "Delete");
        if (!confirmed) return false;
        if (host.Engine.DeleteHistoryEntry(card.Key)) return true;
        feedback.ToastError("It was already gone");
        return false;
    }

    public static async Task ClearAsync(EngineHost host, IItemFeedback feedback)
    {
        bool confirmed = await feedback.ConfirmAsync("Clear synced history?",
            "Removes it here and on your paired devices. This can't be undone.",
            "Clear all");
        if (confirmed) host.Engine.ClearHistory();
    }
}
