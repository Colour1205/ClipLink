using ClipLink.Uninstall;
using Xunit;

namespace ClipLink.Tests;

public class CopyStopperTests
{
    private const string Exe = @"C:\Programs\ClipLink\ClipLink.exe";

    [Fact]
    public void OneThatQuitsInTimeIsLeftAlone()
    {
        var quitting = new FakeCopy(quits: true);

        Assert.Equal(0, CopyStopper.StopAll(new FakeCopies(quitting), Exe, TimeSpan.FromSeconds(1)));

        Assert.False(quitting.Killed);
    }

    [Fact]
    public void OneStillRunningAfterTheGraceIsEnded()
    {
        var testCopy = new FakeCopy(quits: false);

        Assert.Equal(0, CopyStopper.StopAll(new FakeCopies(testCopy), Exe, TimeSpan.Zero));

        Assert.True(testCopy.Killed);
    }

    [Fact]
    public void OneThatWontEndIsCounted()
    {
        var stuck = new FakeCopy(quits: false, dies: false);

        Assert.Equal(1, CopyStopper.StopAll(new FakeCopies(stuck, new FakeCopy(quits: true)), Exe, TimeSpan.Zero));
    }

    [Fact]
    public void AskedOnlyForThisExe()
    {
        var copies = new FakeCopies();

        CopyStopper.StopAll(copies, Exe, TimeSpan.Zero);

        Assert.Equal(Exe, copies.AskedFor);
    }

    private sealed class FakeCopies(params IRunningCopy[] copies) : IRunningCopies
    {
        public string? AskedFor { get; private set; }

        public IReadOnlyList<IRunningCopy> Of(string exePath)
        {
            AskedFor = exePath;
            return copies;
        }
    }

    private sealed class FakeCopy(bool quits, bool dies = true) : IRunningCopy
    {
        public bool Killed { get; private set; }

        public bool WaitForExit(TimeSpan timeout) => quits || (Killed && dies);

        public void Kill() => Killed = true;
    }
}
