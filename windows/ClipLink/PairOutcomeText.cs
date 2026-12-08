using ClipboardDaemon.Engine;
using Microsoft.UI.Xaml.Controls;

namespace ClipLink;

// What a pairing by address or by pasted pairing info came to, in words.
internal static class PairOutcomeText
{
    public static (InfoBarSeverity Severity, string Title, string Message) Describe(PairOutcome outcome) => outcome switch
    {
        PairOutcome.Connected => (InfoBarSeverity.Success, "Already paired", ""),
        PairOutcome.PairedByPasscode => (InfoBarSeverity.Success, "Paired", ""),
        PairOutcome.Pending => (InfoBarSeverity.Informational, "Found it",
            "Trust it here and on the other device."),
        PairOutcome.Busy => (InfoBarSeverity.Warning, "Another request is waiting",
            "Answer it first, then try again."),
        PairOutcome.Refused => (InfoBarSeverity.Error, "The other device said no", ""),
        PairOutcome.Unreachable => (InfoBarSeverity.Error, "Nothing answered",
            "Is ClipLink running there?"),
        PairOutcome.InvalidAddress => (InfoBarSeverity.Error, "That isn't an address",
            "Enter an IP address, or paste pairing info."),
        PairOutcome.ThisDevice => (InfoBarSeverity.Warning, "That's this PC", ""),
        PairOutcome.Blocked => (InfoBarSeverity.Warning, "That device is blocked",
            "Unblock it first."),
        _ => (InfoBarSeverity.Error, "ClipLink isn't syncing", ""),
    };

    public static void Show(InfoBar bar, PairOutcome outcome)
    {
        var (severity, title, message) = Describe(outcome);
        Show(bar, severity, title, message);
    }

    public static void Show(InfoBar bar, InfoBarSeverity severity, string title, string message)
    {
        bar.Severity = severity;
        bar.Title = title;
        bar.Message = message;
        bar.IsOpen = true;
    }
}
