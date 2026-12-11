using System.ComponentModel;
using ClipboardDaemon.Engine;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace ClipLink;

// The pairing view's Discoverability control, in its header: a DropDownButton
// reading "Discoverability: <option in effect>" whose menu switches it.
// Follows a change made in Settings while it is shown.
internal sealed class DiscoverabilityButton
{
    private readonly DropDownButton button;
    private readonly EngineHost host;
    private readonly List<RadioMenuFlyoutItem> items = new();

    public DiscoverabilityButton(DropDownButton button, EngineHost host)
    {
        this.button = button;
        this.host = host;
        var menu = new MenuFlyout { Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.BottomEdgeAlignedRight };
        foreach (var mode in DiscoverabilityChoices.All)
        {
            var item = new RadioMenuFlyoutItem
            {
                Text = DiscoverabilityChoices.Label(mode),
                GroupName = "Discoverability",
                Tag = mode,
            };
            item.Click += (_, _) => host.SetDiscoverability(mode);
            items.Add(item);
            menu.Items.Add(item);
        }
        button.Flyout = menu;
        button.Loaded += (_, _) =>
        {
            host.PropertyChanged += Host_PropertyChanged;
            Show();
        };
        button.Unloaded += (_, _) => host.PropertyChanged -= Host_PropertyChanged;
    }

    private void Host_PropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(EngineHost.Discoverability)) Show();
    }

    private void Show()
    {
        Discoverability mode = host.Discoverability;
        button.Content = $"Discoverability: {DiscoverabilityChoices.Label(mode)}";
        foreach (var item in items) item.IsChecked = (Discoverability)item.Tag == mode;
    }
}
