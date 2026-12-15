using System.IO;
using System.Runtime.InteropServices;

namespace ClipLink.Uninstall;

// Windows writes some paths as a known folder's id and the rest
// ("{6D809377-...}\ClipLink\ClipLink.exe" for Program Files): this turns
// them back into plain paths. Anything else comes back as it was.
internal static class KnownFolderPath
{
    public static string Expand(string path)
    {
        int end = path.IndexOf('}');
        if (!path.StartsWith('{') || end < 0 || !Guid.TryParse(path[..(end + 1)], out Guid id)) return path;
        if (SHGetKnownFolderPath(id, 0, 0, out nint folder) != 0) return path;
        try
        {
            return Path.Join(Marshal.PtrToStringUni(folder), path[(end + 1)..]);
        }
        finally
        {
            Marshal.FreeCoTaskMem(folder);
        }
    }

    [DllImport("shell32.dll")]
    private static extern int SHGetKnownFolderPath([MarshalAs(UnmanagedType.LPStruct)] Guid id, uint flags, nint token, out nint path);
}
