using ClipboardDaemon.Storage;
using Xunit;

namespace ClipLink.Tests;

// Each legacy-25 peer's floor, kept on disk (HistoryFloors).
public sealed class HistoryFloorsTests : IDisposable
{
    private readonly string dir = Path.Combine(Path.GetTempPath(), "ClipLinkTests", "floors-" + Guid.NewGuid().ToString("N"));

    private string FilePath => Path.Combine(dir, "historyfloors.json");

    public void Dispose()
    {
        try { Directory.Delete(dir, recursive: true); } catch (IOException) { }
    }

    [Fact]
    public void A_floor_only_rises_and_survives_a_restart()
    {
        var floors = new HistoryFloors(FilePath);
        Assert.Null(floors.Get("phone"));

        floors.Raise("phone", 500);
        floors.Raise("phone", 300); // lower: kept at 500
        floors.Raise("tablet", 100);

        var reloaded = new HistoryFloors(FilePath);
        Assert.Equal(500, reloaded.Get("phone"));
        Assert.Equal(100, reloaded.Get("tablet"));
        Assert.Null(reloaded.Get("other"));
    }

    [Fact]
    public void A_dropped_floor_is_gone_after_a_restart_too()
    {
        var floors = new HistoryFloors(FilePath);
        floors.Raise("phone", 500);
        floors.Raise("tablet", 100);

        floors.Drop("phone");
        floors.Drop("nobody");

        Assert.Null(floors.Get("phone"));
        var reloaded = new HistoryFloors(FilePath);
        Assert.Null(reloaded.Get("phone"));
        Assert.Equal(100, reloaded.Get("tablet"));
    }

    [Fact]
    public void A_file_that_does_not_parse_starts_empty()
    {
        Directory.CreateDirectory(dir);
        File.WriteAllText(FilePath, "not json");

        var floors = new HistoryFloors(FilePath);

        Assert.Null(floors.Get("phone"));
        floors.Raise("phone", 7);
        Assert.Equal(7, new HistoryFloors(FilePath).Get("phone"));
    }
}
