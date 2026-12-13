using System.Diagnostics;

namespace ClipLink.Uninstall;

// Makes sure no ClipLink runs from the exe being removed before its files
// go: one that holds a file open would keep it, and one still running would
// write new ones. Each copy gets the time left of one shared grace period to
// finish quitting (the installer asked the real one to, --quit), then is
// ended. A test copy (--label) was never asked, so it is ended at the end of
// the grace period.
internal static class CopyStopper
{
    private static readonly TimeSpan AfterKill = TimeSpan.FromSeconds(5);

    // How many are still running.
    public static int StopAll(IRunningCopies running, string exePath, TimeSpan grace)
    {
        var clock = Stopwatch.StartNew();
        int left = 0;
        foreach (var copy in running.Of(exePath))
        {
            var remaining = grace - clock.Elapsed;
            if (copy.WaitForExit(remaining > TimeSpan.Zero ? remaining : TimeSpan.Zero)) continue;
            if (!TryKill(copy)) left++;
        }
        return left;
    }

    private static bool TryKill(IRunningCopy copy)
    {
        try
        {
            copy.Kill();
        }
        catch (Exception ex) when (ex is InvalidOperationException or System.ComponentModel.Win32Exception)
        {
            // gone already, or not ours to end: the wait below tells which
        }
        return copy.WaitForExit(AfterKill);
    }
}
