using System.IO;

namespace ClipLink.Uninstall;

// Deletes a folder and everything really in it. A link inside it (a junction
// or symbolic link) is removed itself and never followed, so nothing outside
// the folder can go with it. Read-only files go too.
internal static class FolderPurge
{
    private static readonly EnumerationOptions Everything = new()
    {
        AttributesToSkip = 0, // hidden and system files too
        IgnoreInaccessible = false,
        RecurseSubdirectories = false,
    };

    // Each folder, retried while something in it is still in use (a ClipLink
    // that is still quitting): the paths that couldn't be deleted, if any.
    public static IReadOnlyList<string> DeleteAll(IEnumerable<string> folders, int attempts, TimeSpan pause)
    {
        var roots = folders.ToList();
        var failed = new List<string>();
        for (int attempt = 1; attempt <= attempts; attempt++)
        {
            failed = roots.SelectMany(Delete).ToList();
            if (failed.Count == 0 || attempt == attempts) break;
            Thread.Sleep(pause);
        }
        return failed;
    }

    // The paths that couldn't be deleted; none if the folder is gone (or
    // never was). Only an absolute path is taken.
    public static IReadOnlyList<string> Delete(string folder)
    {
        if (!Path.IsPathFullyQualified(folder)) return [folder];
        var failed = new List<string>();
        var root = new DirectoryInfo(folder);
        if (root.Exists) DeleteDirectory(root, failed);
        return failed;
    }

    private static void DeleteDirectory(DirectoryInfo directory, List<string> failed)
    {
        if (!IsLink(directory))
        {
            foreach (var entry in Entries(directory, failed))
            {
                if (entry is DirectoryInfo child) DeleteDirectory(child, failed);
                else TryDelete(entry, failed);
            }
        }
        // A junction or directory link: RemoveDirectory takes the link only.
        TryDelete(directory, failed);
    }

    private static List<FileSystemInfo> Entries(DirectoryInfo directory, List<string> failed)
    {
        try
        {
            return directory.EnumerateFileSystemInfos("*", Everything).ToList();
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            failed.Add(directory.FullName);
            return [];
        }
    }

    private static void TryDelete(FileSystemInfo entry, List<string> failed)
    {
        try
        {
            if (!IsLink(entry) && entry.Attributes.HasFlag(FileAttributes.ReadOnly))
            {
                entry.Attributes &= ~FileAttributes.ReadOnly;
            }
            if (entry is DirectoryInfo directory) directory.Delete(recursive: false);
            else entry.Delete();
        }
        catch (DirectoryNotFoundException) { }
        catch (FileNotFoundException) { }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            failed.Add(entry.FullName);
        }
    }

    private static bool IsLink(FileSystemInfo entry) => entry.Attributes.HasFlag(FileAttributes.ReparsePoint);
}
