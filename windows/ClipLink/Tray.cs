using H.NotifyIcon;
using H.NotifyIcon.Core;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml.Controls;

namespace ClipLink;

// The notification-area icon: a left click toggles the tray flyout, a double
// click opens the window, a right click shows a small Fluent menu with Open
// and Quit, and it carries the balloon notifications (what a share did, a
// sync that can't start).
internal sealed class Tray : IDisposable
{
    // What the icon's clicks do. FlyoutShowing: whether the flyout is open
    // (or was until the press that is now clicking); ToggleFlyout gets that
    // answer, taken at the press.
    public sealed record Actions(Action Open, Action Quit, Func<bool> FlyoutShowing, Action<bool> ToggleFlyout);

    private readonly TaskbarIcon icon;
    private readonly Actions actions;
    private readonly DispatcherQueue dispatcher;
    private readonly TrayClickGate clicks = new(FlyoutNative.GetDoubleClickTime());
    private readonly DispatcherQueueTimer singleClick;
    private bool showingAtPress;

    public Tray(string toolTip, Actions actions)
    {
        this.actions = actions;
        dispatcher = DispatcherQueue.GetForCurrentThread();
        singleClick = dispatcher.CreateTimer();
        singleClick.IsRepeating = false;
        singleClick.Tick += (_, _) => OnSingleClickDue();

        var openItem = new MenuFlyoutItem { Text = "Open", Icon = new SymbolIcon(Symbol.OpenWith) };
        openItem.Click += (_, _) => actions.Open();
        var quitItem = new MenuFlyoutItem { Text = "Quit", Icon = new SymbolIcon(Symbol.Cancel) };
        quitItem.Click += (_, _) => actions.Quit();

        // Short labels: the flyout's own window is sized from its items, and
        // a long one ("Quit ClipLink") is cut short.
        var menu = new MenuFlyout();
        menu.Items.Add(openItem);
        menu.Items.Add(new MenuFlyoutSeparator());
        menu.Items.Add(quitItem);

        icon = new TaskbarIcon
        {
            ToolTipText = toolTip,
            Icon = AppIcon.Tray(),
            // The menu is a real WinUI flyout (in a window of its own), so it
            // follows the theme and looks like the rest of the app.
            ContextMenuMode = ContextMenuMode.SecondWindow,
            ContextFlyout = menu,
            // The left button's clicks are told apart here (TrayClickGate).
            NoLeftClickDelay = true,
        };
        // false: no Efficiency Mode - the engine syncs while the window is
        // hidden, and Windows must not throttle it.
        icon.ForceCreate(false);
        icon.TrayIcon.MessageWindow.MouseEventReceived += (_, e) => dispatcher.TryEnqueue(() => OnMouse(e.MouseEvent));
    }

    private void OnMouse(MouseEvent mouse)
    {
        long now = Environment.TickCount64;
        switch (mouse)
        {
            case MouseEvent.IconLeftMouseDown:
                showingAtPress = actions.FlyoutShowing();
                break;
            case MouseEvent.IconLeftMouseUp:
                if (clicks.Up(now) is long due)
                {
                    singleClick.Stop();
                    singleClick.Interval = TimeSpan.FromMilliseconds(Math.Max(1, due - now));
                    singleClick.Start();
                }
                break;
            case MouseEvent.IconLeftDoubleClick or MouseEvent.IconDoubleClick:
                if (clicks.DoubleClick(now) != TrayClickGate.Click.Double) break;
                singleClick.Stop();
                actions.Open();
                break;
        }
    }

    private void OnSingleClickDue()
    {
        if (clicks.Due(Environment.TickCount64) == TrayClickGate.Click.Single) actions.ToggleFlyout(showingAtPress);
    }

    // A Windows notification from the icon (clicking it opens the window).
    // Windows cuts the text at 255 characters.
    public void Notify(string title, string text, bool warning)
    {
        if (text.Length > 250) text = text[..249] + "…";
        icon.ShowNotification(title, text, warning ? NotificationIcon.Warning : NotificationIcon.Info);
    }

    public void Dispose()
    {
        singleClick.Stop();
        icon.Dispose();
    }
}
