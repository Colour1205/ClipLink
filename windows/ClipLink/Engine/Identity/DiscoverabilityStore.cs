using ClipboardDaemon.Engine;

namespace ClipboardDaemon.Identity;

// The Discoverability setting, one word in a text file beside the auto connect
// switch ("on", "pairing" or "off"). Missing - a fresh install, or the first
// run of the build that has the setting - means On, the way every build before
// it behaved, and that is written down at once. Loaded with the other stores,
// before discovery starts, so a hidden PC never sends a first beacon.
public class DiscoverabilityStore
{
    private readonly object gate = new();
    private readonly string path;
    private Discoverability mode;

    public DiscoverabilityStore(string label)
    {
        string app_data_dir = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        Directory.CreateDirectory(Path.Combine(app_data_dir, "ClipboardDaemon"));
        path = Path.Combine(app_data_dir, "ClipboardDaemon", $"discoverability{label}.txt");
        Load();
    }

    public Discoverability Mode
    {
        get { lock (gate) { return mode; } }
    }

    public void Set(Discoverability next)
    {
        lock (gate)
        {
            if (mode == next) return;
            mode = next;
            Save();
        }
    }

    private void Load()
    {
        try
        {
            if (File.Exists(path))
            {
                // Anything unknown (a newer build's word) reads as On, the default.
                mode = Parse(File.ReadAllText(path).Trim());
                return;
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            // Chosen but unreadable now (a passing lock): On for this run, and
            // the saved choice is left as it is.
            Console.WriteLine($"Could not read the discoverability setting ({ex.Message}) - On for now.");
            mode = Discoverability.On;
            return;
        }
        mode = Discoverability.On;
        Save();
    }

    // (Inside the lock, or before the store is shared.) A failed write keeps
    // the choice in memory for this run.
    private void Save()
    {
        try
        {
            File.WriteAllText(path, Format(mode));
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            Console.WriteLine($"Could not save the discoverability setting: {ex.Message}");
        }
    }

    public static string Format(Discoverability value) => value switch
    {
        Discoverability.Off => "off",
        Discoverability.WhenPairing => "pairing",
        _ => "on",
    };

    public static Discoverability Parse(string text) => text switch
    {
        "off" => Discoverability.Off,
        "pairing" => Discoverability.WhenPairing,
        _ => Discoverability.On,
    };
}
