using ClipLink.Uninstall;
using Xunit;

namespace ClipLink.Tests;

public class OwnShortcutsTests
{
    private const string Exe = @"C:\Programs\ClipLink\ClipLink.exe";
    private const string OtherExe = @"D:\build\ClipLink.exe";

    [Fact]
    public void EveryLabelsShortcutToThisExeGoesOthersStay()
    {
        using var sendTo = new TempFolder();
        using var programs = new TempFolder();
        var targets = new Dictionary<string, string>
        {
            [sendTo.File("ClipLink.lnk")] = Exe,
            [sendTo.File("ClipLink (test).lnk")] = Exe.ToUpperInvariant(),
            [programs.File("ClipLink (test) A1B2C3.lnk")] = Exe,
            [programs.File("ClipLink (dev).lnk")] = OtherExe,
            [programs.File("Notepad.lnk")] = Exe,
        };
        foreach (string link in targets.Keys) File.WriteAllText(link, "");

        var failed = OwnShortcuts.Delete([sendTo.Path, programs.Path, sendTo.File("missing")], Exe, link => targets[link]);

        Assert.Empty(failed);
        Assert.Empty(sendTo.Names());
        Assert.Equal(["ClipLink (dev).lnk", "Notepad.lnk"], programs.Names());
    }

    [Fact]
    public void AShortcutThatCantBeReadStays()
    {
        using var programs = new TempFolder();
        File.WriteAllText(programs.File("ClipLink.lnk"), "");

        OwnShortcuts.Delete([programs.Path], Exe, _ => null);

        Assert.Equal(["ClipLink.lnk"], programs.Names());
    }
}
