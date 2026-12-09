using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Animation;

namespace ClipLink;

// A short error message at the bottom of a window: it fades out after three
// seconds. Only errors get one. Something that worked says nothing - the
// window already shows it - and a green "done" message that stays up, or
// pops up after every click, is just noise.
internal static class ErrorToast
{
    public static void Show(Panel host, string title, string? message, double maxWidth = 560)
    {
        var bar = new InfoBar
        {
            Title = title,
            Message = message ?? "",
            Severity = InfoBarSeverity.Error,
            IsOpen = true,
            IsClosable = false,
            MaxWidth = maxWidth,
            Margin = new Thickness(0, 8, 0, 0),
        };
        host.Children.Add(bar);
        while (host.Children.Count > 3) host.Children.RemoveAt(0);

        var timer = host.DispatcherQueue.CreateTimer();
        // Kept on the bar itself: a timer nothing refers to can be collected
        // before it fires, and the toast then never goes away.
        bar.Tag = timer;
        timer.Interval = TimeSpan.FromSeconds(3);
        timer.IsRepeating = false;
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            var fade = new Storyboard();
            var opacity = new DoubleAnimation { To = 0, Duration = TimeSpan.FromMilliseconds(300) };
            Storyboard.SetTarget(opacity, bar);
            Storyboard.SetTargetProperty(opacity, "Opacity");
            fade.Children.Add(opacity);
            fade.Completed += (_, _) => host.Children.Remove(bar);
            fade.Begin();
        };
        timer.Start();
    }
}
