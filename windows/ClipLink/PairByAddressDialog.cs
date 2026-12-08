using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace ClipLink;

// The pairing view's "Enter address": an address (or pairing info) and
// Connect, with this PC's own addresses under the box for pairing the other
// way round. Stays open with the result until it is closed.
internal static class PairByAddressDialog
{
    public static async Task ShowAsync(EngineHost host)
    {
        var box = new TextBox { PlaceholderText = "Address or pairing info", MinWidth = 320 };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(box, "Address or pairing info");
        var own = new TextBlock
        {
            Style = (Style)Application.Current.Resources["CaptionSecondary"],
            TextWrapping = TextWrapping.Wrap,
            IsTextSelectionEnabled = true,
            Margin = new Thickness(0, 8, 0, 0),
            Visibility = Visibility.Collapsed,
        };
        var connecting = new ProgressBar { IsIndeterminate = true, Margin = new Thickness(0, 12, 0, 0) };
        var busy = new DelayedIndicator(connecting);
        var result = new InfoBar { IsOpen = false, IsClosable = false, Margin = new Thickness(0, 12, 0, 0) };
        var dialog = new ContentDialog
        {
            Title = "Enter address",
            Content = new StackPanel { Children = { box, own, connecting, result } },
            PrimaryButtonText = "Connect",
            CloseButtonText = "Close",
            DefaultButton = ContentDialogButton.Primary,
        };
        _ = ShowOwnAddressesAsync(host, own);

        bool pairing = false;
        dialog.PrimaryButtonClick += async (_, args) =>
        {
            // Never closes on Connect: the result shows here.
            args.Cancel = true;
            if (pairing) return;
            string address = box.Text.Trim();
            if (address.Length == 0)
            {
                PairOutcomeText.Show(result, InfoBarSeverity.Warning, "Enter an address first", "");
                box.Focus(FocusState.Programmatic);
                return;
            }
            var deferral = args.GetDeferral();
            pairing = true;
            dialog.IsPrimaryButtonEnabled = false;
            result.IsOpen = false;
            busy.Start();
            try
            {
                // Never throws; up to ~20 s when nothing answers.
                var outcome = await host.Engine.PairByAddressAsync(address);
                Console.WriteLine($"[app] pair by address: {outcome}");
                PairOutcomeText.Show(result, outcome);
            }
            finally
            {
                pairing = false;
                dialog.IsPrimaryButtonEnabled = true;
                busy.Stop();
                deferral.Complete();
            }
        };
        await App.MainAppWindow.ShowDialogAsync(dialog);
    }

    // "This PC: ..." - what to type into the other device when pairing that
    // way from there.
    private static async Task ShowOwnAddressesAsync(EngineHost host, TextBlock own)
    {
        var addresses = await Task.Run(PairingCode.LanAddresses);
        if (host.Engine.TailscaleAddress is { } tailscale && !addresses.Contains(tailscale)) addresses.Add(tailscale);
        own.Text = addresses.Count == 0 ? "" : $"This PC: {string.Join(" · ", addresses)}";
        own.Visibility = addresses.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
    }
}
