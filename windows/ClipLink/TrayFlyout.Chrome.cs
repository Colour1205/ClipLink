using System.Numerics;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Hosting;
using Windows.Graphics;
using WinRT.Interop;

namespace ClipLink;

// The tray flyout's window: borderless with rounded corners and acrylic, not
// on the taskbar or in Alt+Tab, placed above the notification area
// (FlyoutPlacement), sliding in as Windows' own flyouts do, and gone once it
// isn't the active window any more (FlyoutDismiss), on Escape, or on another
// click on the tray icon.
public sealed partial class TrayFlyout
{
    private nint hwnd;
    private readonly FlyoutDismiss dismiss = new();
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? dismissPoll;
    private long? dismissedAt;

    private void SetUpChrome()
    {
        hwnd = WindowNative.GetWindowHandle(this);
        if (!App.Options.IsDefaultLabel) Title = $"ClipLink ({App.Options.Label})";
        AppWindow.SetIcon(AppIcon.Path);
        AppWindow.IsShownInSwitchers = false;
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.IsResizable = false;
            presenter.IsMaximizable = false;
            presenter.IsMinimizable = false;
            presenter.SetBorderAndTitleBar(false, false);
        }
        FlyoutNative.MakeToolWindow(hwnd);
        FlyoutNative.RemoveFrame(hwnd);
        FlyoutNative.RoundCorners(hwnd);
        FlyoutNative.UseDarkFrame(hwnd, Root.ActualTheme == ElementTheme.Dark);
        Root.ActualThemeChanged += (sender, _) => FlyoutNative.UseDarkFrame(hwnd, sender.ActualTheme == ElementTheme.Dark);
        SystemBackdrop = new ActiveAcrylicBackdrop();
        Activated += OnActivated;
        // Closing it (Alt+F4) only hides it: it is made once.
        AppWindow.Closing += (_, e) =>
        {
            if (App.IsQuitting) return;
            e.Cancel = true;
            Hide();
        };
    }

    public bool IsOpen => AppWindow.IsVisible;

    // Open now, or gone a moment ago because it stopped being the active
    // window - which the press on the tray icon now asking to toggle it may
    // have done. (Closed any other way - by an earlier click on the icon,
    // say - a quick click on the icon opens it again.)
    public bool IsOpenOrJustClosed => IsOpen || (dismissedAt is long at && Environment.TickCount64 - at < 400);

    // activate: false only for a debug build's --flyout, which must not take
    // the focus from whatever the user is doing.
    public void Open(bool activate)
    {
        if (IsOpen) return;
        Attach();
        Place();
        AppWindow.Show(activate);
        if (activate)
        {
            Activate();
            FlyoutNative.SetForegroundWindow(hwnd);
            DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
            {
                FocusFirstItem();
                // Windows didn't let it come to the front: the next click
                // elsewhere still closes it.
                if (IsOpen && !isActive && dismiss.ShownInactive()) StartDismissPoll();
            });
        }
        SlideIn();
    }

    public void Hide()
    {
        if (!IsOpen) return;
        dialog?.Hide();
        dismiss.Reset();
        dismissPoll?.Stop();
        ShowDropZone(false);
        AppWindow.Hide();
        Detach();
    }

    // Gone because another window is in front now (see IsOpenOrJustClosed).
    private void Dismiss()
    {
        if (!IsOpen) return;
        Hide();
        dismissedAt = Environment.TickCount64;
    }

    // In the corner of the work area by the notification area, on the screen
    // whose taskbar has it (not the one the pointer happens to be on: the
    // icon can be picked with the keyboard). With no taskbar running, the
    // main screen.
    private void Place()
    {
        nint taskbar = FlyoutNative.TrayTaskbar();
        var display = taskbar != 0
            ? DisplayArea.GetFromWindowId(Win32Interop.GetWindowIdFromWindow(taskbar), DisplayAreaFallback.Primary)
            : DisplayArea.Primary;
        var work = Box(display.WorkArea);
        double scale = FlyoutNative.ScaleAt(work.X + work.Width / 2, work.Y + work.Height / 2);
        var place = FlyoutPlacement.Place(Box(display.OuterBounds), work, scale);
        slideFrom = FlyoutPlacement.TaskbarEdge(Box(display.OuterBounds), work);
        AppWindow.MoveAndResize(new RectInt32(place.X, place.Y, place.Width, place.Height));
    }

    private static FlyoutPlacement.Box Box(RectInt32 rect) => new(rect.X, rect.Y, rect.Width, rect.Height);

    private FlyoutPlacement.Edge slideFrom;

    // In from the taskbar's side, fading in (just there with animations off).
    private void SlideIn()
    {
        var visual = ElementCompositionPreview.GetElementVisual(Sheet);
        visual.StopAnimation("Opacity");
        visual.Opacity = 1;
        if (!MotionPreference.Enabled) return;
        try
        {
            ElementCompositionPreview.SetIsTranslationEnabled(Sheet, true);
            var compositor = visual.Compositor;
            var ease = compositor.CreateCubicBezierEasingFunction(new Vector2(0.1f, 0.9f), new Vector2(0.2f, 1f));
            const float distance = 40;
            var from = slideFrom switch
            {
                FlyoutPlacement.Edge.Top => new Vector3(0, -distance, 0),
                FlyoutPlacement.Edge.Left => new Vector3(-distance, 0, 0),
                FlyoutPlacement.Edge.Right => new Vector3(distance, 0, 0),
                _ => new Vector3(0, distance, 0),
            };
            var move = compositor.CreateVector3KeyFrameAnimation();
            move.InsertKeyFrame(0f, from);
            move.InsertKeyFrame(1f, Vector3.Zero, ease);
            move.Duration = TimeSpan.FromMilliseconds(250);
            visual.StartAnimation("Translation", move);
            var fade = compositor.CreateScalarKeyFrameAnimation();
            fade.InsertKeyFrame(0f, 0f);
            fade.InsertKeyFrame(1f, 1f, ease);
            fade.Duration = TimeSpan.FromMilliseconds(160);
            visual.StartAnimation("Opacity", fade);
        }
        catch (Exception ex)
        {
            // Only the movement is lost.
            Console.WriteLine($"[flyout] slide failed: {ex.Message}");
        }
    }

    // ---- going away ------------------------------------------------------------

    private bool isActive;

    private void OnActivated(object sender, WindowActivatedEventArgs e)
    {
        isActive = e.WindowActivationState != WindowActivationState.Deactivated;
        if (!IsOpen) return;
        if (e.WindowActivationState != WindowActivationState.Deactivated)
        {
            dismiss.Reset();
            dismissPoll?.Stop();
            return;
        }
        // Another window in front now (a confirmation is in this one): gone,
        // unless the press there may be a drag coming in.
        if (dismiss.Deactivated(FlyoutNative.AnyButtonDown()))
        {
            Dismiss();
            return;
        }
        StartDismissPoll();
    }

    private void StartDismissPoll()
    {
        if (dismissPoll == null)
        {
            dismissPoll = DispatcherQueue.CreateTimer();
            dismissPoll.Interval = TimeSpan.FromMilliseconds(100);
            dismissPoll.IsRepeating = true;
            dismissPoll.Tick += (_, _) =>
            {
                if (dismiss.Poll(FlyoutNative.AnyButtonDown())) Dismiss();
                else if (!dismiss.IsWatching) dismissPoll.Stop();
            };
        }
        dismissPoll.Start();
    }
}
