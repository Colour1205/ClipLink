using Microsoft.UI.Xaml;
using Windows.ApplicationModel.DataTransfer;

namespace ClipLink;

// Files, a picture or text dropped on the tray flyout go to your devices, as
// on the Synced page (DropSender). While something is dragged over it, a
// dashed drop zone says where it goes.
public sealed partial class TrayFlyout
{
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? dropLeaveTimer;

    private void Root_DragOver(object sender, DragEventArgs e)
    {
        dropLeaveTimer?.Stop();
        dismiss.DragOver();
        if (draggingOut || !DropSender.CanTake(e.DataView))
        {
            e.AcceptedOperation = DataPackageOperation.None;
            ShowDropZone(false);
            return;
        }
        e.AcceptedOperation = DataPackageOperation.Copy;
        e.DragUIOverride.Caption = "Send";
        ShowDropZone(true);
    }

    // Also raised moving from one element to the next, just before that one's
    // DragEnter: the zone goes only if none follows.
    private void Root_DragLeave(object sender, DragEventArgs e)
    {
        if (dropLeaveTimer == null)
        {
            dropLeaveTimer = DispatcherQueue.CreateTimer();
            dropLeaveTimer.Interval = TimeSpan.FromMilliseconds(80);
            dropLeaveTimer.IsRepeating = false;
            dropLeaveTimer.Tick += (_, _) => ShowDropZone(false);
        }
        dropLeaveTimer.Stop();
        dropLeaveTimer.Start();
    }

    private async void Root_Drop(object sender, DragEventArgs e)
    {
        dropLeaveTimer?.Stop();
        ShowDropZone(false);
        if (draggingOut || !DropSender.CanTake(e.DataView)) return;
        var deferral = e.GetDeferral();
        try
        {
            await DropSender.SendAsync(host, e.DataView, this);
        }
        finally
        {
            deferral.Complete();
        }
    }

    private void ShowDropZone(bool show)
    {
        if (show)
        {
            // With none connected it waits in Synced for them.
            int devices = host.ConnectedCount;
            DropText.Text = devices > 0 ? $"Send to {Format.Count(devices, "device", "devices")}" : "Send to your devices";
        }
        DropZone.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
    }
}
