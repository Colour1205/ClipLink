using System.ComponentModel;
using ClipboardDaemon.Engine;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace ClipLink;

// The pairing view's Discoverability control: a DropDownButton showing the
// option in effect (its eye and its name) whose menu switches it. Follows a
// change made in Settings while it is shown.
internal sealed class DiscoverabilityButton
{
    private readonly DropDownButton button;
    private readonly EngineHost host;
    private readonly FontIcon icon = new() { FontSize = 16 };
    private readonly TextBlock label = new();
    private readonly List<RadioMenuFlyoutItem> items = new();

    public DiscoverabilityButton(DropDownButton button, EngineHost host)
    {
        this.button = button;
        this.host = host;
        button.Content = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 8,
            Children = { icon, label },
        };
        var menu = new MenuFlyout { Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.BottomEdgeAlignedLeft };
        foreach (var mode in DiscoverabilityChoices.All)
        {
            var item = new RadioMenuFlyoutItem
            {
                Text = DiscoverabilityChoices.Label(mode),
                Icon = new FontIcon { Glyph = DiscoverabilityChoices.Glyph(mode) },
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
        icon.Glyph = DiscoverabilityChoices.Glyph(mode);
        label.Text = DiscoverabilityChoices.Label(mode);
        foreach (var item in items) item.IsChecked = (Discoverability)item.Tag == mode;
        AutomationProperties.SetName(button, $"Discoverability: {label.Text}");
        ToolTipService.SetToolTip(button, "Discoverability");
    }
}
