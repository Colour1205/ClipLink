using System.ComponentModel;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace ClipLink;

// The navigation pane's device rows, below Synced, Devices and a separator:
// one NavigationViewItem per EngineHost.NavDevices row (the same list, in the
// same order, as the phones' device chips), with a green dot while that device
// is connected. Kept in step by id, so a row keeps its place and selection.
internal sealed class NavDeviceItems
{
    public const string TagPrefix = "device:";

    private readonly NavigationView navigation;
    private readonly NavigationViewItemSeparator separator;
    private readonly EngineHost host;
    private readonly Dictionary<DeviceSourceRow, NavigationViewItem> items = new();

    public NavDeviceItems(NavigationView navigation, NavigationViewItemSeparator separator, EngineHost host)
    {
        this.navigation = navigation;
        this.separator = separator;
        this.host = host;
        host.NavDevices.CollectionChanged += (_, _) => Sync();
        Sync();
    }

    // The device id a menu item's tag names, or null for any other item.
    public static string? DeviceIdOf(object? tag) =>
        tag is string text && text.StartsWith(TagPrefix, StringComparison.Ordinal) ? text[TagPrefix.Length..] : null;

    // The item for a device, if it has a row.
    public NavigationViewItem? ItemFor(string deviceId) =>
        items.FirstOrDefault(pair => pair.Key.Id == deviceId).Value;

    private void Sync()
    {
        var rows = host.NavDevices;
        foreach (var gone in items.Keys.Where(row => !rows.Contains(row)).ToList())
        {
            gone.PropertyChanged -= Row_PropertyChanged;
            if (ReferenceEquals(navigation.SelectedItem, items[gone]))
            {
                // Its device went (unpaired, its last item deleted): back to
                // every device - once the history update that removed it is done.
                navigation.DispatcherQueue.TryEnqueue(() => navigation.SelectedItem ??= navigation.MenuItems[0]);
            }
            navigation.MenuItems.Remove(items[gone]);
            items.Remove(gone);
        }
        int first = navigation.MenuItems.IndexOf(separator) + 1;
        for (int i = 0; i < rows.Count; i++)
        {
            var row = rows[i];
            if (!items.TryGetValue(row, out var item))
            {
                items[row] = item = Make(row);
                row.PropertyChanged += Row_PropertyChanged;
                navigation.MenuItems.Insert(first + i, item);
                continue;
            }
            int at = navigation.MenuItems.IndexOf(item);
            if (at != first + i)
            {
                // Taking it out clears the selection: a moved device stays picked.
                bool picked = ReferenceEquals(navigation.SelectedItem, item);
                navigation.MenuItems.RemoveAt(at);
                navigation.MenuItems.Insert(first + i, item);
                if (picked) navigation.SelectedItem = item;
            }
        }
        separator.Visibility = rows.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private static NavigationViewItem Make(DeviceSourceRow row)
    {
        var item = new NavigationViewItem
        {
            Tag = TagPrefix + row.Id,
            // This PC: a monitor; another device: the Devices page's glyph.
            Icon = new FontIcon { Glyph = DeviceGlyphs.For(row.IsThisPC) },
        };
        if (!row.IsThisPC)
        {
            item.InfoBadge = new InfoBadge { Style = (Style)Application.Current.Resources["SuccessDotInfoBadgeStyle"] };
        }
        Show(item, row);
        return item;
    }

    private void Row_PropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (sender is DeviceSourceRow row && items.TryGetValue(row, out var item)) Show(item, row);
    }

    private static void Show(NavigationViewItem item, DeviceSourceRow row)
    {
        item.Content = row.Label;
        ToolTipService.SetToolTip(item, row.Label);
        AutomationProperties.SetName(item, row.AutomationName);
        if (item.InfoBadge is { } dot) dot.Visibility = row.Online ? Visibility.Visible : Visibility.Collapsed;
    }
}
