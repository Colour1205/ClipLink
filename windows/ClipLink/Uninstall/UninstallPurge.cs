using Microsoft.Toolkit.Uwp.Notifications;
using Microsoft.Win32;

namespace ClipLink.Uninstall;

// ClipLink.exe --purge, run by the uninstaller (and only by it: an update
// installs over the top and never uninstalls): everything ClipLink made for
// this user that the user wouldn't see is removed - File Explorer's entries,
// the notification and tray registrations, the sign-in entry, its shortcuts,
// and every file and folder it wrote, every test copy's included. None of it
// is kept. The clipboard isn't read or touched: a file copied from ClipLink's
// folders is simply gone, like the rest. Nothing is saved on the way
// (--unregister saves the setting it turns off; this doesn't, so no settings
// file is made again). Each step runs on its own, so one that fails can't
// leave the others undone.
internal static class UninstallPurge
{
    // The installer asked the real ClipLink to quit just before (--quit):
    // this long for it to finish, then any copy still running is ended.
    private static readonly TimeSpan QuitGrace = TimeSpan.FromSeconds(10);

    // A file still held by something else is tried again for a few seconds.
    private const int Attempts = 10;
    private static readonly TimeSpan Pause = TimeSpan.FromMilliseconds(500);

    public static int Run(AppOptions options)
    {
        string exe = Environment.ProcessPath ?? throw new InvalidOperationException("Can't tell where ClipLink.exe is.");

        int running = CopyStopper.StopAll(new RunningCopies(), exe, QuitGrace);
        if (running > 0) Console.WriteLine($"[purge] {running} ClipLink still running");
        bool done = running == 0;
        done &= Step("Share to ClipLink", () => ShellIntegration.For(options).Unregister());
        // The toast library's COM activator and AppUserModelId registration,
        // and its icon folder: nothing else removes them.
        done &= Step("notification registration", ToastNotificationManagerCompat.Uninstall);
        done &= Step("registry entries", () => new RegistryCrumbs(Registry.CurrentUser, exe).Remove());
        done &= Report(OwnShortcuts.Delete(OwnShortcuts.Folders(), exe, ToastShortcut.TargetOf));
        done &= Report(FolderPurge.DeleteAll(OwnedFolders.All(), Attempts, Pause));
        return done ? 0 : 1;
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

    private static bool Report(IReadOnlyList<string> left)
    {
        foreach (string what in left) Console.WriteLine($"[purge] couldn't delete {what}");
        return left.Count == 0;
    }
}
