using System.IO;

namespace ClipLink.Uninstall;

// Every folder ClipLink writes to. Each is ClipLink's alone, whole - every
// test copy's (--label) files included - so uninstalling removes them whole.
internal static class OwnedFolders
{
    public static IReadOnlyList<string> All() =>
    [
        Under(Environment.SpecialFolder.ApplicationData, "ClipboardDaemon"), // keys, pairings, history, received files
        Under(Environment.SpecialFolder.LocalApplicationData, "ClipLink"),   // settings, logs
        Path.Combine(Path.GetTempPath(), "ClipLink"),                        // files opened or dropped
        Path.Combine(Path.GetTempPath(), "ClipLink-update"),                 // downloaded updates (Updates\UpdateFolder.cs)
    ];

    // "" if Windows has no such folder for this user: FolderPurge refuses a
    // path that isn't absolute, rather than one under the working folder.
    private static string Under(Environment.SpecialFolder folder, string name)
    {
        string root = Environment.GetFolderPath(folder, Environment.SpecialFolderOption.DoNotVerify);
        return root.Length == 0 ? "" : Path.Combine(root, name);
    }
}
