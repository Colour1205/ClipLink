namespace ClipLink;

// When the tray flyout goes away after it stops being the active window. At
// once when that wasn't a click (Alt+Tab, the Windows key). After a click
// elsewhere, once the button is let go - unless that press was the start of a
// drag that came over the flyout (files dragged in from a folder): it stays
// for the drop, and for the next click elsewhere. Fed by a short poll while
// the flyout shows without being active. Plain C# on purpose (no WinUI), so
// ClipLink.Tests can link it in.
internal sealed class FlyoutDismiss
{
    private bool watching, pressed, dragCame;

    public bool IsWatching => watching;

    // The flyout stopped being the active window. True: close it now.
    public bool Deactivated(bool buttonDown)
    {
        if (!buttonDown)
        {
            watching = false;
            return true;
        }
        watching = pressed = true;
        dragCame = false;
        return false;
    }

    // Shown without becoming the active window (Windows can refuse it the
    // front): the next click elsewhere closes it. True: start polling.
    public bool ShownInactive()
    {
        if (watching) return false;
        watching = true;
        pressed = dragCame = false;
        return true;
    }

    // Something is being dragged over the flyout.
    public void DragOver() => dragCame = true;

    // Each poll: whether a mouse button is down. True: close it now.
    public bool Poll(bool buttonDown)
    {
        if (!watching) return false;
        if (buttonDown)
        {
            if (!pressed) dragCame = false; // a new press
            pressed = true;
            return false;
        }
        if (!pressed) return false;
        pressed = false;
        if (dragCame) return false;
        watching = false;
        return true;
    }

    // Shown again, active, or closed: nothing to watch.
    public void Reset() => watching = pressed = dragCame = false;
}
