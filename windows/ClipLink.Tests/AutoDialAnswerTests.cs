using ClipboardDaemon.Engine;
using Xunit;

namespace ClipLink.Tests;

// Who is kept when a dial this PC made on its own is answered - see AutoDialAnswer.
public class AutoDialAnswerTests
{
    private const string Dialled = "AAA";
    private const string Other = "BBB";

    [Fact]
    public void The_dialled_trusted_device_is_kept()
    {
        Assert.Equal(AutoDialAnswer.Expected, AutoDialAnswers.Classify(Dialled, Dialled, answeredTrusted: true));
    }

    [Fact]
    public void Another_trusted_device_at_that_address_is_kept_as_itself()
    {
        Assert.Equal(AutoDialAnswer.OtherTrustedDevice, AutoDialAnswers.Classify(Dialled, Other, answeredTrusted: true));
    }

    [Fact]
    public void A_stranger_at_a_trusted_device_s_old_address_is_dropped()
    {
        Assert.Equal(AutoDialAnswer.Drop, AutoDialAnswers.Classify(Dialled, Other, answeredTrusted: false));
    }

    [Fact]
    public void The_dialled_device_is_dropped_once_it_is_no_longer_trusted()
    {
        Assert.Equal(AutoDialAnswer.Drop, AutoDialAnswers.Classify(Dialled, Dialled, answeredTrusted: false));
    }
}
