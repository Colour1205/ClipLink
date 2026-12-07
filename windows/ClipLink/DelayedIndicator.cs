using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;

namespace ClipLink;

// A busy indicator for work that may be slow: it shows only once the work
// has run for Delay, and only while it is still running - quick work never
// flashes it.
internal sealed class DelayedIndicator
{
    public static readonly TimeSpan Delay = TimeSpan.FromMilliseconds(500);

    private readonly UIElement element;
    private readonly DispatcherQueueTimer timer;

    public bool IsRunning { get; private set; }

    public DelayedIndicator(UIElement element)
    {
        this.element = element;
        element.Visibility = Visibility.Collapsed;
        timer = DispatcherQueue.GetForCurrentThread().CreateTimer();
        timer.Interval = Delay;
        timer.IsRepeating = false;
        timer.Tick += (_, _) =>
        {
            if (IsRunning) element.Visibility = Visibility.Visible;
        };
    }

    public void Start()
    {
        if (IsRunning) return;
        IsRunning = true;
        timer.Start();
    }

    public void Stop()
    {
        IsRunning = false;
        timer.Stop();
        element.Visibility = Visibility.Collapsed;
    }

    public void Set(bool running)
    {
        if (running) Start();
        else Stop();
    }
}
