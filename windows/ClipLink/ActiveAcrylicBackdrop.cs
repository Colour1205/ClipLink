using Microsoft.UI.Composition;
using Microsoft.UI.Composition.SystemBackdrops;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;

namespace ClipLink;

// Desktop acrylic that always looks active, as Windows' own flyouts do. (The
// stock DesktopAcrylicBackdrop turns to a flat colour whenever its window
// isn't the active one; the tray flyout closes then anyway, but shown without
// focus - while a drag comes over it - it should still look like itself.)
// Follows the window content's theme.
internal sealed partial class ActiveAcrylicBackdrop : SystemBackdrop
{
    private DesktopAcrylicController? controller;
    private SystemBackdropConfiguration? configuration;

    protected override void OnTargetConnected(ICompositionSupportsSystemBackdrop connectedTarget, XamlRoot xamlRoot)
    {
        base.OnTargetConnected(connectedTarget, xamlRoot);
        configuration = new SystemBackdropConfiguration { IsInputActive = true };
        if (xamlRoot.Content is FrameworkElement root)
        {
            configuration.Theme = ThemeOf(root);
            root.ActualThemeChanged += (sender, _) =>
            {
                if (configuration != null) configuration.Theme = ThemeOf(sender);
            };
        }
        controller = new DesktopAcrylicController();
        controller.AddSystemBackdropTarget(connectedTarget);
        controller.SetSystemBackdropConfiguration(configuration);
    }

    protected override void OnTargetDisconnected(ICompositionSupportsSystemBackdrop disconnectedTarget)
    {
        controller?.RemoveSystemBackdropTarget(disconnectedTarget);
        controller?.Dispose();
        controller = null;
        configuration = null;
        base.OnTargetDisconnected(disconnectedTarget);
    }

    private static SystemBackdropTheme ThemeOf(FrameworkElement root) =>
        root.ActualTheme == ElementTheme.Dark ? SystemBackdropTheme.Dark : SystemBackdropTheme.Light;
}
