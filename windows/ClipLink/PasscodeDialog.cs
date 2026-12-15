using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace ClipLink;

// The passcode: saved through the engine (deriving its key is slow, so off the
// UI thread), and the small dialog that asks for one when auto connect is
// turned on without one.
internal static class PasscodeDialog
{
    // Null when saved, else what went wrong (to show under the box).
    public static async Task<string?> SaveAsync(EngineHost host, string passcode)
    {
        try
        {
            if (!await host.Engine.SetPasscodeAsync(passcode)) return "Enter a passcode first.";
            return null;
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[app] couldn't save the passcode: {ex.Message}");
            return $"Couldn't save the passcode: {ex.Message}";
        }
        finally
        {
            host.RefreshPasscode();
        }
    }

    // True once a passcode was saved (which turns auto connect on); false if
    // cancelled.
    public static async Task<bool> AskAsync(EngineHost host)
    {
        var box = new PasswordBox { PlaceholderText = "Passcode", Width = 280 };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(box, "Passcode");
        var error = new TextBlock
        {
            Style = (Style)Application.Current.Resources["CaptionTextBlockStyle"],
            Foreground = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["SystemFillColorCriticalBrush"],
            TextWrapping = TextWrapping.Wrap,
            Margin = new Thickness(0, 8, 0, 0),
            Visibility = Visibility.Collapsed,
        };
        var dialog = new ContentDialog
        {
            Title = "Set a passcode",
            Content = new StackPanel { Children = { box, error } },
            PrimaryButtonText = "Save",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        bool saved = false;
        dialog.PrimaryButtonClick += async (_, args) =>
        {
            var deferral = args.GetDeferral();
            try
            {
                string passcode = box.Password ?? "";
                string? problem = passcode.Trim().Length == 0 ? "Enter a passcode first." : await SaveAsync(host, passcode);
                saved = problem == null;
                args.Cancel = !saved;
                error.Text = problem ?? "";
                error.Visibility = problem == null ? Visibility.Collapsed : Visibility.Visible;
            }
            finally
            {
                deferral.Complete();
            }
        };
        await App.MainAppWindow.ShowDialogAsync(dialog);
        return saved;
    }
}
