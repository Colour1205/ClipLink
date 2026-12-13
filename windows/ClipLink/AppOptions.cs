using System.IO;
using System.Text.RegularExpressions;
using ClipboardDaemon.Engine;

namespace ClipLink;

// The command line. Normal use is none at all, or --background (how the
// sign-in entry starts it: tray icon only, no window).
//   --background            start hidden in the tray
//   --share <path>...       share these files (File Explorer's "Share to
//                           ClipLink" and Send To > ClipLink run this): the
//                           running ClipLink does it, or this one starts -
//                           in the tray - and does
//   --unregister            take "Share to ClipLink" out of File Explorer
//                           (and turn its setting off), then exit
//   --quit                  quit the running ClipLink, then exit (what the
//                           installer does before it updates or removes it)
//   --purge                 remove everything ClipLink keeps for this user -
//                           every test copy's too - then exit (what the
//                           uninstaller does). Takes no other option.
// The rest run a second, separate ClipLink next to the real one, for
// testing: its own data (label), ports, and nothing that reaches the
// network or the clipboard - so no Windows Firewall prompt either.
//   --label <name>          data files suffixed <name> instead of "default":
//                           another identity, history, trust list, ...
//   --port <n>              TCP port to listen on (default 49000)
//   --discovery-port <n>    UDP port for LAN discovery (default 49000)
//   --loopback-only         listen on 127.0.0.1 only, no LAN discovery
//   --no-clipboard          never read or write the system clipboard
//   --theme light|dark      fixed theme instead of following Windows
// Debug builds only, sent to the running test copy (with its --label):
//   --flyout                open or close its tray flyout, without taking
//                           the focus
//   --demo-receive          show its first file that hasn't arrived as
//                           arriving (EngineHost.Demo.cs)
//   --simulate-ip-loss <s>  close its IP links to devices with BLE keys and
//                           refuse IP with them for <s> seconds, as if Wi-Fi
//                           had gone (the hot standby takes over)
// Debug builds only, for the copy being started:
//   --advert-discoverable true|false
//                           whether the BLE advert asks to be discoverable
//                           (default true)
public sealed record AppOptions
{
    public bool Background { get; init; }
    // Absolute (resolved against this process's working folder), so the
    // running copy can use them.
    public IReadOnlyList<string>? SharePaths { get; init; }
    public bool Unregister { get; init; }
    public bool Quit { get; init; }
    public bool Purge { get; init; }
    // Started by Windows because a notification's button or body was clicked
    // while ClipLink wasn't running (-Embedding, the COM activation of an
    // unpackaged app's notification). Whatever the notification was about
    // died with the process that posted it, so there is nothing to do.
    public bool ToastLaunch { get; init; }
    public string Label { get; init; } = ClipLinkEngine.DefaultLabel;
    public int Port { get; init; } = ClipLinkEngine.DefaultPort;
    public int DiscoveryPort { get; init; } = ClipLinkEngine.DefaultPort;
    public bool LoopbackOnly { get; init; }
    public bool NoClipboard { get; init; }
    public string? Theme { get; init; }
    // One of InstancePipe's debug commands, for the running copy, and its
    // seconds (--simulate-ip-loss).
    public string? DebugCommand { get; init; }
    public int? DebugSeconds { get; init; }
    // Only debug builds can turn it off (--advert-discoverable false).
    public bool AdvertDiscoverable { get; init; } = true;

    public bool IsDefaultLabel => Label == ClipLinkEngine.DefaultLabel;

    public EngineOptions EngineOptions => new()
    {
        DiscoveryPort = DiscoveryPort,
        WatchClipboard = !NoClipboard,
        LoopbackOnly = LoopbackOnly,
        // Read once, by EngineHost.Start. Idle until a device has BLE keys.
        // Loopback test copies have no Bluetooth to link over.
        BleCentral = LoopbackOnly ? null : new Bluetooth.WinBleCentral(),
        BlePeripheral = LoopbackOnly ? null : new Bluetooth.WinGattServer(AdvertDiscoverable),
    };

    // The label ends up in file names, a mutex name and a pipe name.
    private static readonly Regex SafeLabel = new("^[A-Za-z0-9_-]{1,32}$");

    // Null (with error saying why) if the command line doesn't make sense -
    // better than quietly falling back to the real "default" data.
    public static AppOptions? Parse(string[] args, out string? error)
    {
        var options = new AppOptions();
        error = null;
        for (int i = 0; i < args.Length; i++)
        {
            string arg = args[i];
            string name = arg.ToLowerInvariant();
            if (name is "-embedding" or "-toastactivated" || name.StartsWith("----appnotificationactivated", StringComparison.Ordinal))
            {
                options = options with { ToastLaunch = true };
                continue;
            }
            string? Value()
            {
                if (i + 1 < args.Length) return args[++i];
                return null;
            }
            switch (name)
            {
                case "--background":
                    options = options with { Background = true };
                    break;
                case "--share":
                    // Everything after it is a path.
                    options = options with { SharePaths = args[(i + 1)..].Select(FullPath).ToList() };
                    i = args.Length;
                    break;
                case "--unregister":
                    options = options with { Unregister = true };
                    break;
                case "--quit":
                    options = options with { Quit = true };
                    break;
                case "--purge":
                    // Alone, so it can't be mistaken for something a test
                    // copy (--label) does to its own data only.
                    if (args.Length != 1)
                    {
                        error = "--purge removes all of ClipLink's data, every label's, and takes no other option.";
                        return null;
                    }
                    options = options with { Purge = true };
                    break;
                case "--label":
                    string? label = Value();
                    if (label == null || !SafeLabel.IsMatch(label))
                    {
                        error = "--label needs a name of up to 32 letters, digits, '-' or '_'.";
                        return null;
                    }
                    options = options with { Label = label };
                    break;
                case "--port":
                case "--discovery-port":
                    if (!int.TryParse(Value(), out int port) || port is < 1 or > 65535)
                    {
                        error = $"{arg} needs a port number (1-65535).";
                        return null;
                    }
                    options = name == "--port" ? options with { Port = port } : options with { DiscoveryPort = port };
                    break;
                case "--loopback-only":
                    options = options with { LoopbackOnly = true };
                    break;
                case "--no-clipboard":
                    options = options with { NoClipboard = true };
                    break;
                case "--theme":
                    string? theme = Value()?.ToLowerInvariant();
                    if (theme is not ("light" or "dark"))
                    {
                        error = "--theme needs light or dark.";
                        return null;
                    }
                    options = options with { Theme = theme };
                    break;
#if DEBUG
                case "--flyout":
                    options = options with { DebugCommand = InstancePipe.Flyout };
                    break;
                case "--demo-receive":
                    options = options with { DebugCommand = InstancePipe.DemoReceive };
                    break;
                case "--simulate-ip-loss":
                    if (!int.TryParse(Value(), out int seconds) || seconds is < 1 or > 3600)
                    {
                        error = "--simulate-ip-loss needs a number of seconds (1-3600).";
                        return null;
                    }
                    options = options with { DebugCommand = InstancePipe.SimulateIpLoss, DebugSeconds = seconds };
                    break;
                case "--advert-discoverable":
                    string? discoverable = Value()?.ToLowerInvariant();
                    if (discoverable is not ("true" or "false"))
                    {
                        error = "--advert-discoverable needs true or false.";
                        return null;
                    }
                    options = options with { AdvertDiscoverable = discoverable == "true" };
                    break;
#endif
                default:
                    error = $"Unknown option: {arg}";
                    return null;
            }
        }
        return options;
    }

    private static string FullPath(string path)
    {
        try
        {
            return Path.GetFullPath(path);
        }
        catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException)
        {
            return path; // not a path at all - it's reported as not found
        }
    }

    // The options that pick which ClipLink this is (everything but
    // --background, --share, --unregister, --quit and --purge), to start the same one again
    // at sign-in - and from File Explorer's "Share to ClipLink".
    public string IdentityArguments()
    {
        var parts = new List<string>();
        if (!IsDefaultLabel) parts.Add($"--label {Label}");
        if (Port != ClipLinkEngine.DefaultPort) parts.Add($"--port {Port}");
        if (DiscoveryPort != ClipLinkEngine.DefaultPort) parts.Add($"--discovery-port {DiscoveryPort}");
        if (LoopbackOnly) parts.Add("--loopback-only");
        if (NoClipboard) parts.Add("--no-clipboard");
        return string.Join(' ', parts);
    }
}
