using System.Runtime.Versioning;
using Microsoft.Win32;

namespace ClipLink.Uninstall;

// What ClipLink and Windows wrote about this exe in the user's registry
// (HKCU), other than "Share to ClipLink" (ShellIntegration) and the toast
// library's registration: the sign-in entry and Task Manager's switch for it,
// the tray icon's settings and the notification settings. Only entries that
// are this exe's are removed. Tests pass a scratch key as the root.
[SupportedOSPlatform("windows")]
internal sealed class RegistryCrumbs(RegistryKey root, string exePath)
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ApprovedKey = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";
    private const string TrayIconsKey = @"Control Panel\NotifyIconSettings";
    private const string NotificationsKey = @"Software\Microsoft\Windows\CurrentVersion\Notifications\Settings";
    private const string FileVerbsKey = @"Software\Classes\*\shell";

    public void Remove()
    {
        RemoveSignInEntries();
        RemoveTrayIcons();
        RemoveFileVerbs();
        root.DeleteSubKeyTree($@"{NotificationsKey}\{ToastIdentity.AumidOf(exePath)}", throwOnMissingSubKey: false);
    }

    // "ClipLink" (and a test copy's "ClipLink (<label>)") when it starts this
    // exe; another ClipLink.exe's entry isn't ours to switch off. Then Task
    // Manager's on/off for every such name left without an entry.
    private void RemoveSignInEntries()
    {
        using (var run = root.OpenSubKey(RunKey, writable: true))
        {
            foreach (string name in SignInNames(run))
            {
                if (Starts(run!.GetValue(name) as string)) run.DeleteValue(name, throwOnMissingValue: false);
            }
        }
        using var approved = root.OpenSubKey(ApprovedKey, writable: true);
        using var runLeft = root.OpenSubKey(RunKey);
        foreach (string name in SignInNames(approved))
        {
            if (runLeft?.GetValue(name) == null) approved!.DeleteValue(name, throwOnMissingValue: false);
        }
    }

    private static IEnumerable<string> SignInNames(RegistryKey? key) =>
        key?.GetValueNames().Where(name => name == "ClipLink" || (name.StartsWith("ClipLink (", StringComparison.Ordinal) && name.EndsWith(')'))).ToList()
        ?? [];

    // Windows' record of each tray icon (shown, hidden, where), per exe.
    private void RemoveTrayIcons()
    {
        using var icons = root.OpenSubKey(TrayIconsKey, writable: true);
        if (icons == null) return;
        foreach (string id in icons.GetSubKeyNames())
        {
            using var icon = icons.OpenSubKey(id);
            if (icon?.GetValue("ExecutablePath") is string path && IsThisExe(KnownFolderPath.Expand(path)))
            {
                icons.DeleteSubKeyTree(id, throwOnMissingSubKey: false);
            }
        }
    }

    // "Share to ClipLink" verbs of test copies run from this exe (the real
    // one's goes with ShellIntegration.Unregister).
    private void RemoveFileVerbs()
    {
        using var verbs = root.OpenSubKey(FileVerbsKey, writable: true);
        if (verbs == null) return;
        foreach (string name in verbs.GetSubKeyNames().Where(name => name.StartsWith("ClipLink.Share", StringComparison.Ordinal)))
        {
            using var command = verbs.OpenSubKey($@"{name}\command");
            if (Starts(command?.GetValue("") as string)) verbs.DeleteSubKeyTree(name, throwOnMissingSubKey: false);
        }
    }

    // Whether a command line starts this exe.
    private bool Starts(string? command) => command?.Contains(exePath, StringComparison.OrdinalIgnoreCase) == true;

    private bool IsThisExe(string path) => string.Equals(path, exePath, StringComparison.OrdinalIgnoreCase);
}
