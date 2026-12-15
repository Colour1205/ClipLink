using Xunit;

namespace ClipLink.Tests;

// Which item ClipLink put on the clipboard, until something newer comes.
public class CurrentClipTests
{
    private static HashSet<string> Keys(params string[] keys) => new(keys);

    [Fact]
    public void Marked_until_something_newer_comes_to_the_top()
    {
        var current = new CurrentClip();
        current.Mark("b", newest: "a");
        Assert.False(current.Follow("a", Keys("a", "b")));
        Assert.Equal("b", current.Key);
        Assert.True(current.Follow("c", Keys("c", "a", "b")));
        Assert.Null(current.Key);
    }

    [Fact]
    public void Gone_when_the_item_is()
    {
        var current = new CurrentClip();
        current.Mark("b", newest: "a");
        Assert.True(current.Follow("a", Keys("a")));
        Assert.Null(current.Key);
    }

    [Fact]
    public void Nothing_marked_nothing_changes()
    {
        Assert.False(new CurrentClip().Follow("a", Keys("a")));
    }
}
