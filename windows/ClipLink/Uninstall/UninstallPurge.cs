using Microsoft.Win32;

namespace ClipLink.Uninstall;

// ClipLink.exe --purge, run by the uninstaller (and only by it: an update
// installs over the top and never uninstalls): everything ClipLink made for
// this user that the user wouldn't see is removed - File Explorer's entries,
// the notification and tray registrations, the sign-in entry, and every file
// and folder it wrote, every test copy's included. None of it is kept. The
// clipboard isn't read or touched: a file copied from ClipLink's folders is
// simply gone, like the rest. Nothing is saved on the way (--unregister
// saves the setting it turns off; this doesn't, so no settings file is made
// again).
internal static class UninstallPurge
{
    // ClipLink was asked to quit just before (--quit); a file it still holds
    // while it goes is tried again for a few seconds.
    private const int Attempts = 10;
    private static readonly TimeSpan Pause = TimeSpan.FromMilliseconds(500);

    public static int Run(AppOptions options)
    {
        bool done = Program.RemoveShellEntries(options);
        done &= Step("Start menu shortcut", ToastShortcut.RemoveInstalled);
        done &= Step("registry entries", () =>
            new RegistryCrumbs(Registry.CurrentUser, Environment.ProcessPath ?? throw new InvalidOperationException("Can't tell where ClipLink.exe is.")).Remove());

        var left = FolderPurge.DeleteAll(OwnedFolders.All(), Attempts, Pause);
        foreach (string path in left) Console.WriteLine($"[purge] couldn't delete {path}");
        return done && left.Count == 0 ? 0 : 1;
    }

    private static bool Step(string what, Action action)
    {
        try
        {
            action();
            return true;
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[purge] couldn't remove the {what}: {ex.Message}");
            return false;
        }
    }
}
