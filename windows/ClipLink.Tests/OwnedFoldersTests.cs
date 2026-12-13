using ClipLink.Uninstall;
using Xunit;

namespace ClipLink.Tests;

public class OwnedFoldersTests
{
    [Fact]
    public void AreClipLinksOwnFoldersOnly()
    {
        string roaming = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        string temp = Path.GetTempPath();

        Assert.Equal(
            [
                Path.Combine(roaming, "ClipboardDaemon"),
                Path.Combine(local, "ClipLink"),
                Path.Combine(temp, "ClipLink"),
                Path.Combine(temp, "ClipLink-update"),
            ],
            OwnedFolders.All());
        Assert.All(OwnedFolders.All(), folder => Assert.True(Path.IsPathFullyQualified(folder)));
    }
}
