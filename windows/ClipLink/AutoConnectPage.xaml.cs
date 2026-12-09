using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.System;

namespace ClipLink;

// Settings > Auto connect (also the pairing view's Auto connect button). On,
// with a passcode: devices that have the same passcode pair by themselves.
// Off: as if no passcode were set, but it stays stored for turning it back
// on. Turning it on with no passcode asks for one (PasscodeDialog).
public sealed partial class AutoConnectPage : Page, IGoesBack
{
    private readonly EngineHost host = App.Host;
    private readonly DelayedIndicator passcodeBusy;
    private bool loadingToggle;

    public AutoConnectPage()
    {
        InitializeComponent();
        Title.ItemsSource = new[] { "Settings", "Auto connect" };
        WheelScroll.Attach(Scroller);
        Header.Attach(Scroller);
        passcodeBusy = new DelayedIndicator(PasscodeBusy);
        Loaded += (_, _) => Refresh();
    }

    private void Refresh()
    {
        host.RefreshPasscode();
        loadingToggle = true;
        AutoConnectToggle.IsOn = host.AutoConnect;
        loadingToggle = false;
        bool set = host.HasPasscode;
        SetPasscodeText.Text = set ? "Change passcode" : "Set passcode";
        PasscodeBox.PlaceholderText = set ? "New passcode" : "Passcode";
        ClearPasscodeButton.Visibility = set ? Visibility.Visible : Visibility.Collapsed;
    }

    // The breadcrumb's "Settings", Escape, Alt+Left or the mouse's back button.
    public bool GoBack()
    {
        App.MainAppWindow.Navigate(typeof(SettingsPage));
        return true;
    }

    private void Title_ItemClicked(BreadcrumbBar sender, BreadcrumbBarItemClickedEventArgs args)
    {
        if (args.Index == 0) GoBack();
    }

    private void Back_Invoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        args.Handled = GoBack();
    }

    // ---- the switch ----------------------------------------------------------

    private async void AutoConnectToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (loadingToggle) return;
        bool on = AutoConnectToggle.IsOn;
        // On with no passcode yet: asked for one first (setting the first
        // passcode turns it on); cancelled, it stays off.
        if (on && !host.HasPasscode) await PasscodeDialog.AskAsync(host);
        else if (!host.Engine.SetAutoConnect(on)) App.MainAppWindow.ToastError("Couldn't change that", "Set a passcode first.");
        Refresh();
    }

    // ---- the passcode --------------------------------------------------------

    private void ShowPasscodeError(string? error)
    {
        PasscodeError.Text = error ?? "";
        PasscodeError.Visibility = error == null ? Visibility.Collapsed : Visibility.Visible;
    }

    private void PasscodeBox_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key != VirtualKey.Enter) return;
        e.Handled = true;
        SetPasscode_Click(sender, e);
    }

    private async void SetPasscode_Click(object sender, RoutedEventArgs e)
    {
        if (passcodeBusy.IsRunning) return;
        string passcode = PasscodeBox.Password ?? "";
        // The only rule, on every platform: not blank (it's trimmed).
        if (passcode.Trim().Length == 0)
        {
            ShowPasscodeError("Enter a passcode first.");
            PasscodeBox.Focus(FocusState.Programmatic);
            return;
        }
        ShowPasscodeError(null);
        passcodeBusy.Start();
        SetPasscodeButton.IsEnabled = ClearPasscodeButton.IsEnabled = false;
        try
        {
            ShowPasscodeError(await PasscodeDialog.SaveAsync(host, passcode));
            PasscodeBox.Password = "";
        }
        finally
        {
            passcodeBusy.Stop();
            SetPasscodeButton.IsEnabled = ClearPasscodeButton.IsEnabled = true;
            Refresh();
        }
    }

    // Removing the passcode turns auto connect off too.
    private async void ClearPasscode_Click(object sender, RoutedEventArgs e)
    {
        bool confirmed = await App.MainAppWindow.ConfirmAsync("Remove passcode?", null, "Remove");
        if (!confirmed) return;
        try
        {
            host.Engine.ClearPasscode();
            ShowPasscodeError(null);
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[app] couldn't clear the passcode: {ex.Message}");
            ShowPasscodeError($"Couldn't remove the passcode: {ex.Message}");
        }
        Refresh();
    }
}
