using System.ComponentModel;
using System.Diagnostics;
using System.IO;

namespace ClipLink.Uninstall;

// A ClipLink still running from the exe being removed.
internal interface IRunningCopy
{
    bool WaitForExit(TimeSpan timeout);
    void Kill();
}

internal interface IRunningCopies
{
    // Every other process started from this exe (any label), not this one.
    IReadOnlyList<IRunningCopy> Of(string exePath);
}

// The real list: processes named like the exe whose image is that exact file.
internal sealed class RunningCopies : IRunningCopies
{
    public IReadOnlyList<IRunningCopy> Of(string exePath)
    {
        var copies = new List<IRunningCopy>();
        foreach (var process in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(exePath)))
        {
            if (process.Id != Environment.ProcessId && string.Equals(ImageOf(process), exePath, StringComparison.OrdinalIgnoreCase))
            {
                copies.Add(new Copy(process));
            }
            else
            {
                process.Dispose();
            }
        }
        return copies;
    }

    // Null if it can't be read (gone already, or another user's).
    private static string? ImageOf(Process process)
    {
        try
        {
            return process.MainModule?.FileName;
        }
        catch (Exception ex) when (ex is Win32Exception or InvalidOperationException)
        {
            return null;
        }
    }

    private sealed class Copy(Process process) : IRunningCopy
    {
        public bool WaitForExit(TimeSpan timeout) => process.WaitForExit(timeout);

        // Only the process itself: whatever it started (an update's setup)
        // isn't touched.
        public void Kill() => process.Kill();
    }
}
