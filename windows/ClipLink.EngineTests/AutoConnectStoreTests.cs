using ClipboardDaemon.Identity;
using Xunit;

namespace ClipLink.EngineTests;

// Auto connect (PassphraseKeyStore): off behaves as if no passcode were set,
// but keeps the passcode; the first run of the build that has it follows
// whether a passcode is stored.
public class AutoConnectStoreTests
{
    private static string PathOf(string file) => Path.Combine(TestData.Dir, file);

    private static void With(string name, Action<string> test)
    {
        string label = TestData.NewLabel(name);
        try
        {
            test(label);
        }
        finally
        {
            TestData.Delete(label);
        }
    }

    [Fact]
    public void Starts_off_with_no_passcode() => With("acnone", label =>
    {
        var store = new PassphraseKeyStore(label);
        Assert.False(store.AutoConnect);
        Assert.Null(store.GetKey());
        Assert.False(store.SetAutoConnect(true));
        Assert.False(store.AutoConnect);
    });

    [Fact]
    public void The_first_passcode_turns_it_on() => With("acfirst", label =>
    {
        var store = new PassphraseKeyStore(label);
        Assert.True(store.SetPassphrase("secret"));
        Assert.True(store.AutoConnect);
        Assert.NotNull(store.GetKey());
    });

    [Fact]
    public void Off_hides_the_key_but_keeps_the_passcode() => With("acoff", label =>
    {
        var store = new PassphraseKeyStore(label);
        store.SetPassphrase("secret");
        byte[] key = store.GetKey()!;

        Assert.True(store.SetAutoConnect(false));
        Assert.Null(store.GetKey());
        Assert.True(store.HasPassphrase);

        // Kept across a restart, and back on without retyping.
        var reloaded = new PassphraseKeyStore(label);
        Assert.False(reloaded.AutoConnect);
        Assert.True(reloaded.HasPassphrase);
        Assert.Null(reloaded.GetKey());
        Assert.True(reloaded.SetAutoConnect(true));
        Assert.Equal(key, reloaded.GetKey());
        Assert.True(new PassphraseKeyStore(label).AutoConnect);
    });

    [Fact]
    public void Changing_the_passcode_while_off_leaves_it_off() => With("acchange", label =>
    {
        var store = new PassphraseKeyStore(label);
        store.SetPassphrase("one");
        store.SetAutoConnect(false);
        store.SetPassphrase("two");
        Assert.False(store.AutoConnect);
        Assert.Null(store.GetKey());
    });

    [Fact]
    public void Clearing_the_passcode_turns_it_off() => With("acclear", label =>
    {
        var store = new PassphraseKeyStore(label);
        store.SetPassphrase("secret");
        store.Clear();
        Assert.False(store.AutoConnect);
        Assert.False(new PassphraseKeyStore(label).AutoConnect);
    });

    [Fact]
    public void An_older_install_with_a_passcode_starts_on() => With("acmigon", label =>
    {
        new PassphraseKeyStore(label).SetPassphrase("secret");
        // As an older build left it: the key, and no switch saved yet.
        File.Delete(PathOf($"autoconnect{label}.txt"));

        var store = new PassphraseKeyStore(label);
        Assert.True(store.AutoConnect);
        Assert.NotNull(store.GetKey());
        Assert.Equal("on", File.ReadAllText(PathOf($"autoconnect{label}.txt")));
    });

    [Fact]
    public void An_older_install_without_a_passcode_starts_off() => With("acmigoff", label =>
    {
        var store = new PassphraseKeyStore(label);
        Assert.False(store.AutoConnect);
        Assert.Equal("off", File.ReadAllText(PathOf($"autoconnect{label}.txt")));
    });

    [Fact]
    public void A_locked_choice_is_not_overwritten() => With("aclocked", label =>
    {
        var store = new PassphraseKeyStore(label);
        store.SetPassphrase("secret");
        store.SetAutoConnect(false);
        string path = PathOf($"autoconnect{label}.txt");

        // Unreadable but writable for a moment (antivirus, sync): this run follows the
        // passcode, the saved "off" stays.
        using (new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Write))
        {
            Assert.True(new PassphraseKeyStore(label).AutoConnect);
        }
        Assert.Equal("off", File.ReadAllText(path));
        Assert.False(new PassphraseKeyStore(label).AutoConnect);
    });
}
