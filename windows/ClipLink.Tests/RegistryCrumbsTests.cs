using ClipLink.Uninstall;
using System.Runtime.Versioning;
using Microsoft.Win32;
using Xunit;

namespace ClipLink.Tests;

// Against a scratch key under HKCU\Software\ClipLinkTests, laid out like HKCU.
[SupportedOSPlatform("windows")]
public sealed class RegistryCrumbsTests : IDisposable
{
    private const string Run = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string Approved = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";
    private const string TrayIcons = @"Control Panel\NotifyIconSettings";
    private const string Notifications = @"Software\Microsoft\Windows\CurrentVersion\Notifications\Settings";
    private const string Verbs = @"Software\Classes\*\shell";

    private static readonly string LocalAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
    private static readonly string Exe = Path.Combine(LocalAppData, "Programs", "ClipLink", "ClipLink.exe");
    private const string OtherExe = @"C:\src\ClipLink\bin\ClipLink.exe";

    private const string ScratchParent = @"Software\ClipLinkTests";
    private readonly string scratchPath = ScratchParent + @"\" + Guid.NewGuid().ToString("N");
    private readonly RegistryKey root;

    public RegistryCrumbsTests() => root = Registry.CurrentUser.CreateSubKey(scratchPath);

    public void Dispose()
    {
        root.Dispose();
        Registry.CurrentUser.DeleteSubKeyTree(scratchPath, throwOnMissingSubKey: false);
        try
        {
            Registry.CurrentUser.DeleteSubKey(ScratchParent, throwOnMissingSubKey: false); // only once empty
        }
        catch (InvalidOperationException) { } // another test's key is still in it
    }

    private void Remove() => new RegistryCrumbs(root, Exe).Remove();

    private object? Value(string key, string name)
    {
        using var opened = root.OpenSubKey(key);
        return opened?.GetValue(name);
    }

    private bool HasKey(string key)
    {
        using var opened = root.OpenSubKey(key);
        return opened != null;
    }

    private void Set(string key, string name, object value)
    {
        using var created = root.CreateSubKey(key);
        created.SetValue(name, value);
    }

    [Fact]
    public void SignInEntriesThatStartThisExeGoWithTheirTaskManagerSwitch()
    {
        Set(Run, "ClipLink", $"\"{Exe.ToUpperInvariant()}\" --background");
        Set(Run, "ClipLink (test)", $"\"{Exe}\" --background --label test");
        Set(Run, "ClipLink (dev)", $"\"{OtherExe}\" --background --label dev");
        Set(Run, "Steam", "steam.exe");
        foreach (string name in new[] { "ClipLink", "ClipLink (test)", "ClipLink (dev)", "ClipLink (gone)", "Steam" })
        {
            Set(Approved, name, new byte[12]);
        }

        Remove();

        Assert.Null(Value(Run, "ClipLink"));
        Assert.Null(Value(Run, "ClipLink (test)"));
        Assert.NotNull(Value(Run, "ClipLink (dev)"));
        Assert.NotNull(Value(Run, "Steam"));
        Assert.Null(Value(Approved, "ClipLink"));
        Assert.Null(Value(Approved, "ClipLink (test)"));
        Assert.Null(Value(Approved, "ClipLink (gone)"));
        Assert.NotNull(Value(Approved, "ClipLink (dev)"));
        Assert.NotNull(Value(Approved, "Steam"));
    }

    [Fact]
    public void OnlyThisExesTrayIconSettingsGo()
    {
        Set($@"{TrayIcons}\1", "ExecutablePath", Exe.ToLowerInvariant());
        // FOLDERID_LocalAppData, as Windows sometimes writes it.
        Set($@"{TrayIcons}\2", "ExecutablePath", @"{F1B32785-6FBA-4FCF-9D55-7B8E7F157091}\Programs\ClipLink\ClipLink.exe");
        Set($@"{TrayIcons}\3", "ExecutablePath", OtherExe);
        Set($@"{TrayIcons}\4", "ExecutablePath", Exe + ".old");

        Remove();

        Assert.False(HasKey($@"{TrayIcons}\1"));
        Assert.False(HasKey($@"{TrayIcons}\2"));
        Assert.True(HasKey($@"{TrayIcons}\3"));
        Assert.True(HasKey($@"{TrayIcons}\4"));
    }

    [Fact]
    public void ThisExesNotificationSettingsGo()
    {
        Set($@"{Notifications}\{ToastIdentity.AumidOf(Exe)}", "ShowInActionCenter", 1);
        Set($@"{Notifications}\{ToastIdentity.AumidOf(OtherExe)}", "ShowInActionCenter", 1);

        Remove();

        Assert.False(HasKey($@"{Notifications}\{ToastIdentity.AumidOf(Exe)}"));
        Assert.True(HasKey($@"{Notifications}\{ToastIdentity.AumidOf(OtherExe)}"));
    }

    [Fact]
    public void TestCopiesShareVerbsForThisExeGo()
    {
        Set($@"{Verbs}\ClipLink.Share.test\command", "", $"\"{Exe}\" --label test --share \"%1\"");
        Set($@"{Verbs}\ClipLink.Share.dev\command", "", $"\"{OtherExe}\" --label dev --share \"%1\"");
        Set($@"{Verbs}\SomethingElse\command", "", $"\"{Exe}\"");

        Remove();

        Assert.False(HasKey($@"{Verbs}\ClipLink.Share.test"));
        Assert.True(HasKey($@"{Verbs}\ClipLink.Share.dev"));
        Assert.True(HasKey($@"{Verbs}\SomethingElse"));
    }

    [Fact]
    public void NothingThereIsFine()
    {
        Remove();
    }

    [Fact]
    public void AKnownFolderIdIsExpandedAndAPlainPathKept()
    {
        Assert.Equal(Exe, KnownFolderPath.Expand(@"{F1B32785-6FBA-4FCF-9D55-7B8E7F157091}\Programs\ClipLink\ClipLink.exe"));
        Assert.Equal(OtherExe, KnownFolderPath.Expand(OtherExe));
        Assert.Equal("{not a guid}\\x", KnownFolderPath.Expand("{not a guid}\\x"));
    }
}
