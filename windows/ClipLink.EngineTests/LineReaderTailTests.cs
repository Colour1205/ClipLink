using System.Text;
using ClipboardDaemon.Networking;
using Xunit;

namespace ClipLink.EngineTests;

// A BLE stream cut off by a lost packet ends mid-line: that tail is not a
// line (the sim-loss field test read it as one and failed on its Base64).
public class LineReaderTailTests
{
    private static async Task<List<string>> Lines(string text, bool dropsUnended)
    {
        using var reader = new LineReader(new MemoryStream(Encoding.UTF8.GetBytes(text))) { DropsUnendedLast = dropsUnended };
        var lines = new List<string>();
        while (await reader.ReadLineAsync() is { } line) lines.Add(Encoding.UTF8.GetString(line.Span));
        if (dropsUnended) Assert.Equal(text.Length - text.LastIndexOf('\n') - 1, reader.DroppedBytes);
        return lines;
    }

    [Fact]
    public async Task An_unended_last_line_is_still_a_line_by_default()
    {
        Assert.Equal(["one", "tw"], await Lines("one\ntw", dropsUnended: false));
    }

    [Fact]
    public async Task With_drops_unended_last_the_tail_is_dropped_and_counted()
    {
        Assert.Equal(["one"], await Lines("one\nQUJD", dropsUnended: true));
        Assert.Equal(["one", "two"], await Lines("one\ntwo\n", dropsUnended: true));
    }
}
