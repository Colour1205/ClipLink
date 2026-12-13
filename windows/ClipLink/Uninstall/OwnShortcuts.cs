using System.IO;

namespace ClipLink.Uninstall;

// The shortcuts ClipLink made for itself - "Share to ClipLink" in Send To and
// the notification shortcut in the Start menu, the real one's and every test
// copy's ("ClipLink (<label>).lnk", maybe with a hash after it). Only those
// that start this exe go; a shortcut to another ClipLink.exe stays.
internal static class OwnShortcuts
{
    // The paths that couldn't be deleted.
    public static IReadOnlyList<string> Delete(IEnumerable<string> folders, string exePath, Func<string, string?> targetOf)
    {
        var failed = new List<string>();
        foreach (string folder in folders.Where(Directory.Exists))
        {
            foreach (string link in Directory.EnumerateFiles(folder, "ClipLink*.lnk"))
            {
                if (!string.Equals(targetOf(link), exePath, StringComparison.OrdinalIgnoreCase)) continue;
                try
                {
                    File.Delete(link);
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                {
                    failed.Add(link);
                }
            }
        }
        return failed;
    }

    public static IReadOnlyList<string> Folders() =>
    [
        Environment.GetFolderPath(Environment.SpecialFolder.SendTo),
        Environment.GetFolderPath(Environment.SpecialFolder.Programs),
    ];
}
