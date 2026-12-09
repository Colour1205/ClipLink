using System.IO;
using Microsoft.UI.Xaml;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using Windows.Storage.Streams;

namespace ClipLink;

// An item dragged out of ClipLink - a Synced card or tile, the full view's
// picture or file, a row or tile of the tray flyout - into another app or a
// folder carries the item itself, as on the phones: the text, or the file
// (the same copy Open opens, marked as from elsewhere; a picture as a picture
// too). Drag and drop only - never the clipboard. UI thread only.
internal static class ItemDrag
{
    // Copies made for dragging, by item: one still as it was made is dragged
    // again at once (GetFileToOpen reads a big one through to check it).
    private static readonly Dictionary<string, (string Path, long Length, DateTime Written)> copies = new();

    // Puts card into the drag's data. False when there is nothing to carry
    // (a file that hasn't arrived) or the drag was cancelled meanwhile: the
    // drag is cancelled then. releasedMeanwhile: whether the pointer was let
    // go while a big file was being copied out (it would drop wherever the
    // pointer had got to); notReady is then told.
    public static async Task<bool> FillAsync(EngineHost host, HistoryCard? card, DragStartingEventArgs args, Func<bool> releasedMeanwhile, Action notReady)
    {
        // All of a text - the card only has the first 1000 characters.
        string? text = card is { IsText: true } ? host.Engine.GetText(card.Key) ?? card.Text ?? "" : null;
        var content = card == null ? DragContent.None : DragContents.For(text, card.IsLink, card.CanOpen, card.ShowsPicture);
        if (card == null || content == DragContent.None)
        {
            args.Cancel = true;
            return false;
        }
        Console.WriteLine($"[app] dragging out an item ({card.KindText})");
        var data = args.Data;
        data.RequestedOperation = DataPackageOperation.Copy;
        if (text != null)
        {
            data.SetText(text);
            if (content.HasFlag(DragContent.WebLink)) data.SetWebLink(new Uri(text.Trim()));
            return true;
        }
        var deferral = args.GetDeferral();
        try
        {
            string? path = await CopyAsync(host, card);
            var file = path == null ? null : await StorageFile.GetFileFromPathAsync(path);
            // (Nothing is awaited from here on: no release can come in between.)
            if (file == null || releasedMeanwhile())
            {
                if (file != null) notReady();
                args.Cancel = true;
                return false;
            }
            data.SetStorageItems(new[] { file }, true);
            // A picture also drops into an app that takes pictures, not files.
            if (content.HasFlag(DragContent.Bitmap)) data.SetBitmap(RandomAccessStreamReference.CreateFromFile(file));
            return true;
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[app] couldn't start dragging an item: {ex.Message}");
            args.Cancel = true;
            return false;
        }
        finally
        {
            deferral.Complete();
        }
    }

    // As for Open: the first time copies the file out of ClipLink's store.
    private static async Task<string?> CopyAsync(EngineHost host, HistoryCard card)
    {
        if (copies.TryGetValue(card.Key, out var made))
        {
            var info = new FileInfo(made.Path);
            if (info.Exists && info.Length == made.Length && info.LastWriteTimeUtc == made.Written) return made.Path;
        }
        string? path = await Task.Run(() =>
        {
            string? copy = host.Engine.GetFileToOpen(card.Key);
            if (copy != null) FileOpener.MarkAsFromElsewhere(copy);
            return copy;
        });
        if (path != null)
        {
            var info = new FileInfo(path);
            copies[card.Key] = (path, info.Length, info.LastWriteTimeUtc);
        }
        return path;
    }
}
