using System.IO;
using System.Text.Json;

namespace ClipLink;

// The app's own few preferences (the engine's data stays in
// %APPDATA%\ClipboardDaemon): %LOCALAPPDATA%\ClipLink\settings.json, or
// settings-<label>.json for a test copy. A missing or unreadable file is
// just "first run".
internal sealed class AppSettings
{
    // The sign-in entry has been set up once (on by default on first run);
    // from then on it's whatever the user chose.
    public bool SignInStartupConfigured { get; set; }

    // The Synced page shows its cards as a grid rather than a list.
    public bool SyncedGridView { get; set; }

    // The navigation pane is collapsed to icons only.
    public bool NavPaneCollapsed { get; set; }

    // How wide the user dragged Synced's preview pane and Devices' detail
    // pane (epx, PaneSplitter). Null: the pane's own width (WideLayout).
    public double? SyncedPaneWidth { get; set; }
    public double? DevicesPaneWidth { get; set; }

    // A notification when an item arrives from another device while the window
    // isn't in front (PairingNotifications.ShowReceived). Off until chosen:
    // everything copied on a phone would otherwise announce itself.
    public bool NotifyReceivedItems { get; set; }

    // "Show 'Share to ClipLink' in File Explorer" (ShellIntegration). Null
    // until the user chooses: on for the real ClipLink, off for a test copy
    // (another --label) - see ExplorerShareMenuOn.
    public bool? ExplorerShareMenu { get; set; }

    public bool ExplorerShareMenuOn(AppOptions options) => ExplorerShareMenu ?? options.IsDefaultLabel;

    // The Bluetooth fallback (Settings > Bluetooth): on until switched off.
    public bool Bluetooth { get; set; } = true;

    // "Check for updates automatically" (UpdateService): on until switched off.
    public bool CheckForUpdates { get; set; } = true;

    // When GitHub last answered an update check (UTC), by itself or by
    // hand: a restart doesn't ask again within a day. Null: never.
    public DateTime? LastUpdateCheckUtc { get; set; }

    private string path = "";

    public static string Folder => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ClipLink");

    public static AppSettings Load(AppOptions options)
    {
        string path = Path.Combine(Folder, options.IsDefaultLabel ? "settings.json" : $"settings-{options.Label}.json");
        AppSettings? settings = null;
        try
        {
            // (From its backup if the file itself is cut short - see Save.)
            settings = ClipboardDaemon.Storage.SafeFile.Read<AppSettings>(path, json => JsonSerializer.Deserialize<AppSettings>(json)!, "settings");
        }
        catch (Exception ex) when (ex is IOException or JsonException or UnauthorizedAccessException)
        {
            Console.WriteLine($"[settings] couldn't read {path} ({ex.Message}) - using defaults");
        }
        settings ??= new AppSettings();
        settings.path = path;
        return settings;
    }

    public void Save()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            // Written whole and swapped in (SafeFile): a crash midway used to
            // leave a cut-off file, and every setting back at its default.
            ClipboardDaemon.Storage.SafeFile.Write(path, JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true }));
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            Console.WriteLine($"[settings] couldn't save {path}: {ex.Message}");
        }
    }
}
