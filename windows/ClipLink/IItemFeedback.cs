namespace ClipLink;

// Where an item action (ItemActions) asks and tells: the main window, or the
// tray flyout - whichever the action was started from.
internal interface IItemFeedback
{
    void ToastError(string title, string? message = null);

    // True if confirmed.
    Task<bool> ConfirmAsync(string title, string? message, string confirmText);
}
