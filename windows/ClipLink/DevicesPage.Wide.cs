using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace ClipLink;

// Devices on a wide window (WideLayout): the list on the left, the picked
// device's detail in a pane on the right - the first device's while none has
// been picked. No zoom: nothing is covered. A narrow window keeps the
// in-place detail and its zoom.
public sealed partial class DevicesPage
{
    private bool wide;

    private void ApplyLayout()
    {
        if (XamlRoot == null) return;
        bool nowWide = WideLayout.IsWide(XamlRoot.Size.Width);
        if (nowWide != wide)
        {
            zoom.Finish();
            if (nowWide) EnterWide();
            else LeaveWide();
        }
        if (!wide) return;
        if (detailKey == null && !pairViewOpen) FollowFirst();
        SizePane();
    }

    // Wide, the pane takes its column only while it shows a device: with none,
    // the list has the whole page.
    private void SizePane()
    {
        bool shown = wide && DetailZoom.Visibility == Visibility.Visible;
        PaneColumn.Width = new GridLength(shown ? WideLayout.PaneWidth(ActualWidth, App.Settings.DevicesPaneWidth) : 0);
        PaneDivider.Visibility = shown ? Visibility.Visible : Visibility.Collapsed;
    }

    private void SetUpPaneDivider()
    {
        PaneDivider.Resized += (_, grow) =>
        {
            App.Settings.DevicesPaneWidth = WideLayout.PaneWidth(ActualWidth, PaneColumn.Width.Value + grow);
            SizePane();
        };
        PaneDivider.ResizeFinished += (_, _) => App.Settings.Save();
        PaneDivider.ResetRequested += (_, _) =>
        {
            App.Settings.DevicesPaneWidth = null;
            SizePane();
            App.Settings.Save();
        };
    }

    private void EnterWide()
    {
        // A device open in place stays open, now in the pane.
        var open = detailKey is { } key ? FindRow(key) : null;
        if (detailKey != null)
        {
            DetailTitle.Visibility = Visibility.Collapsed;
            if (!pairViewOpen) ListTitle.Visibility = AddDeviceButton.Visibility = DeviceList.Visibility = Visibility.Visible;
            ClearPane();
        }
        wide = true;
        Grid.SetColumn(DetailZoom, 1);
        Grid.SetRow(DetailZoom, 0);
        Grid.SetRowSpan(DetailZoom, 2);
        DetailInner.Margin = new Thickness(24, 20, 36, 32);
        DetailZoom.Background = (Brush)Application.Current.Resources["LayerFillColorDefaultBrush"];
        DetailZoom.BorderBrush = (Brush)Application.Current.Resources["CardStrokeColorDefaultBrush"];
        DetailZoom.BorderThickness = new Thickness(1, 0, 0, 0);
        PaneTitle.Visibility = Visibility.Visible;
        if (open != null) ShowInPane(open);
    }

    private void LeaveWide()
    {
        ClearPane();
        wide = false;
        SizePane();
        Grid.SetColumn(DetailZoom, 0);
        Grid.SetRow(DetailZoom, 1);
        Grid.SetRowSpan(DetailZoom, 1);
        DetailInner.Margin = (Thickness)Application.Current.Resources["PageContentMargin"];
        DetailZoom.Background = null;
        DetailZoom.BorderThickness = new Thickness(0);
        PaneTitle.Visibility = Visibility.Collapsed;
    }

    private void ShowInPane(DeviceRow row)
    {
        if (detailKey != row.PublicKey)
        {
            detailKey = row.PublicKey;
            RefreshDetail();
            DetailView.ChangeView(null, 0, null, disableAnimation: true);
        }
        DetailZoom.Visibility = pairViewOpen ? Visibility.Collapsed : Visibility.Visible;
        SizePane();
    }

    private void ClearPane()
    {
        detailKey = null;
        if (detailRow != null) detailRow.PropertyChanged -= DetailRow_Changed;
        detailRow = null;
        DetailZoom.Visibility = Visibility.Collapsed;
        SizePane();
    }

    // Nothing picked: the first device (paired, else blocked), if any.
    private void FollowFirst()
    {
        if ((host.PairedDevices.FirstOrDefault() ?? host.BlockedDevices.FirstOrDefault()) is { } row) ShowInPane(row);
        else ClearPane();
    }
}
