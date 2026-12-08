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
        PaneColumn.Width = new GridLength(WideLayout.PaneWidth(ActualWidth));
        if (detailKey == null && !pairViewOpen) FollowFirst();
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
        PaneColumn.Width = new GridLength(0);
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
    }

    private void ClearPane()
    {
        detailKey = null;
        if (detailRow != null) detailRow.PropertyChanged -= DetailRow_Changed;
        detailRow = null;
        DetailZoom.Visibility = Visibility.Collapsed;
    }

    // Nothing picked: the first device (paired, else blocked), if any.
    private void FollowFirst()
    {
        if ((host.PairedDevices.FirstOrDefault() ?? host.BlockedDevices.FirstOrDefault()) is { } row) ShowInPane(row);
        else ClearPane();
    }
}
