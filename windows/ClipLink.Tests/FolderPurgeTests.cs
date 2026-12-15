using System.Diagnostics;
using ClipLink.Uninstall;
using Xunit;

namespace ClipLink.Tests;

public class FolderPurgeTests
{
    [Fact]
    public void DeletesEverythingInsideAndTheFolder()
    {
        using var temp = new TempFolder();
        string root = temp.File("ClipboardDaemon");
        string deep = Directory.CreateDirectory(Path.Combine(root, "filestoredefault", "nested")).FullName;
        File.WriteAllText(Path.Combine(root, "historydefault.json"), "{}");
        File.WriteAllText(Path.Combine(deep, "copied.png"), "x");
        string readOnly = Path.Combine(root, "identitydefault.key");
        File.WriteAllText(readOnly, "key");
        File.SetAttributes(readOnly, FileAttributes.ReadOnly | FileAttributes.Hidden | FileAttributes.System);

        Assert.Empty(FolderPurge.Delete(root));

        Assert.False(Directory.Exists(root));
    }

    [Fact]
    public void AJunctionInsideIsRemovedNotFollowed()
    {
        using var temp = new TempFolder();
        using var outside = new TempFolder();
        string kept = outside.File("user's file.txt");
        File.WriteAllText(kept, "mine");
        string root = Directory.CreateDirectory(temp.File("ClipLink")).FullName;
        Junction(Path.Combine(root, "link"), outside.Path);

        Assert.Empty(FolderPurge.Delete(root));

        Assert.False(Directory.Exists(root));
        Assert.True(File.Exists(kept));
    }

    [Fact]
    public void AFolderThatIsItselfAJunctionLosesOnlyTheLink()
    {
        using var temp = new TempFolder();
        using var outside = new TempFolder();
        string kept = outside.File("user's file.txt");
        File.WriteAllText(kept, "mine");
        string root = temp.File("ClipLink");
        Junction(root, outside.Path);

        Assert.Empty(FolderPurge.Delete(root));

        Assert.False(Directory.Exists(root));
        Assert.True(File.Exists(kept));
    }

    [Fact]
    public void AMissingFolderIsAlreadyDone()
    {
        using var temp = new TempFolder();
        Assert.Empty(FolderPurge.Delete(temp.File("never made")));
    }

    [Fact]
    public void ARelativePathIsRefused()
    {
        string name = "purge-relative-" + Guid.NewGuid().ToString("N")[..8];
        Directory.CreateDirectory(name);
        try
        {
            Assert.Equal([name], FolderPurge.Delete(name));
            Assert.True(Directory.Exists(name));
        }
        finally
        {
            Directory.Delete(name);
        }
    }

    [Fact]
    public void AFileInUseIsReportedAndTheRestGoes()
    {
        using var temp = new TempFolder();
        string root = Directory.CreateDirectory(temp.File("ClipLink")).FullName;
        string held = Path.Combine(root, "cliplink.log");
        File.WriteAllText(Path.Combine(root, "settings.json"), "{}");
        using (new FileStream(held, FileMode.Create, FileAccess.Write, FileShare.None))
        {
            var failed = FolderPurge.Delete(root);

            Assert.Contains(held, failed);
            Assert.Equal([held], Directory.GetFiles(root));
        }
        Assert.Empty(FolderPurge.Delete(root));
        Assert.False(Directory.Exists(root));
    }

    [Fact]
    public void DeleteAllTriesAgainWhileAFileIsStillHeld()
    {
        using var temp = new TempFolder();
        string root = Directory.CreateDirectory(temp.File("ClipLink")).FullName;
        string other = Directory.CreateDirectory(temp.File("ClipLink-update")).FullName;
        var stream = new FileStream(Path.Combine(root, "cliplink.log"), FileMode.Create, FileAccess.Write, FileShare.None);
        _ = Task.Delay(150).ContinueWith(_ => stream.Dispose());

        var failed = FolderPurge.DeleteAll([root, other], attempts: 40, TimeSpan.FromMilliseconds(50));

        Assert.Empty(failed);
        Assert.False(Directory.Exists(root));
        Assert.False(Directory.Exists(other));
    }

    // (A junction needs no administrator, unlike a symbolic link.)
    private static void Junction(string link, string target)
    {
        using var mklink = Process.Start(new ProcessStartInfo("cmd.exe", $"/c mklink /J \"{link}\" \"{target}\"")
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
        })!;
        mklink.WaitForExit();
        Assert.Equal(0, mklink.ExitCode);
        Assert.True(new DirectoryInfo(link).Attributes.HasFlag(FileAttributes.ReparsePoint));
    }
}
