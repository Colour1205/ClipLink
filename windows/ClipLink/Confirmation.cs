using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace ClipLink;

// "Delete this item?" and the like: Cancel, the safe choice, first.
internal static class Confirmation
{
    public static ContentDialog Dialog(string title, string? message, string confirmText) => new()
    {
        Title = title,
        Content = message == null ? null : Paragraph(message),
        PrimaryButtonText = "Cancel",
        SecondaryButtonText = confirmText,
        DefaultButton = ContentDialogButton.Primary,
    };

    public static TextBlock Paragraph(string text) => new()
    {
        Text = text,
        TextWrapping = TextWrapping.Wrap,
    };
}
