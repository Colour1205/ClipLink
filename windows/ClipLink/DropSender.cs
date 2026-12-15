using System.IO;
using ClipboardDaemon.Engine;
using ClipboardDaemon.Storage;
using Windows.ApplicationModel.DataTransfer;
using Windows.Graphics.Imaging;
using Windows.Storage;
using Windows.Storage.Streams;

namespace ClipLink;

// Files, a picture or text dropped on ClipLink (the Synced page, the tray
// flyout) from another app or a folder go to your devices, as "Share to
// ClipLink" does: into Synced and out to every device, without touching this
// PC's clipboard. DropPayload decides what goes.
internal static class DropSender
{
    public static bool CanTake(DataPackageView data) => DropPayload.CanTake(new DropPayload.Offer(
        data.Contains(StandardDataFormats.StorageItems) ? Array.Empty<DropPayload.Item>() : null,
        data.Contains(StandardDataFormats.Bitmap), data.Contains(StandardDataFormats.Text), data.Contains(StandardDataFormats.WebLink)));

    public static async Task SendAsync(EngineHost host, DataPackageView data, IItemFeedback feedback)
    {
        // Files that are only in another app (an attachment, say) are copied
        // out first, and deleted once they have been shared.
        string? copies = null;
        try
        {
            var storage = data.Contains(StandardDataFormats.StorageItems) ? await data.GetStorageItemsAsync() : null;
            var items = storage?.Select(item => new DropPayload.Item(item.Name, string.IsNullOrEmpty(item.Path) ? null : item.Path, item is StorageFile)).ToList();
            var offer = new DropPayload.Offer(items, data.Contains(StandardDataFormats.Bitmap),
                data.Contains(StandardDataFormats.Text), data.Contains(StandardDataFormats.WebLink));
            switch (DropPayload.Pick(offer))
            {
                case DropPayload.Kind.Files:
                    var files = DropPayload.SplitFiles(items!);
                    var paths = files.Paths.ToList();
                    foreach (int index in files.ToCopy)
                    {
                        copies ??= Path.Combine(Path.GetTempPath(), "ClipLink", "dropped", Guid.NewGuid().ToString("N"));
                        Directory.CreateDirectory(copies);
                        var folder = await StorageFolder.GetFolderFromPathAsync(copies);
                        var file = (StorageFile)storage![index];
                        paths.Add((await file.CopyAsync(folder, file.Name, NameCollisionOption.GenerateUniqueName)).Path);
                    }
                    // (One with a path that can't be shared is the share's to report.)
                    var skipped = files.Folders.Select(name => new SkippedShare(name, FileSkipReason.Folder, null)).ToList();
                    await App.Instance.ShareAsync(paths, skipped);
                    break;
                case DropPayload.Kind.Picture:
                    var bitmap = await data.GetBitmapAsync();
                    using (var stream = await bitmap.OpenReadAsync())
                    {
                        byte[] png = await ToPngAsync(stream);
                        string? name = await DroppedImageNameAsync(data);
                        await Task.Run(() => host.Engine.ShareImage(png, name));
                    }
                    break;
                case DropPayload.Kind.Text:
                    string text = data.Contains(StandardDataFormats.Text) ? await data.GetTextAsync()
                        : (await data.GetWebLinkAsync()).ToString();
                    await Task.Run(() => host.Engine.ShareText(text));
                    break;
            }
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[app] couldn't send what was dropped: {ex}");
            feedback.ToastError("Couldn't send that", ex.Message);
        }
        finally
        {
            if (copies != null)
            {
                try { Directory.Delete(copies, recursive: true); }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
            }
        }
    }

    // A picture dragged from a browser also brings its HTML (an <img src>) or
    // its address, which can say its original name (see ImageName), as a
    // copied one does. The address is asked only when the HTML holds no
    // picture, and only counts with a picture's extension, because it can be
    // the link the picture was in. Null when neither gives a name, or either
    // can't be read: the name is a nicety, never a reason not to send the
    // picture.
    private static async Task<string?> DroppedImageNameAsync(DataPackageView data)
    {
        try
        {
            string? html = data.Contains(StandardDataFormats.Html) ? await data.GetHtmlFormatAsync() : null;
            if (ImageName.FromHtml(html, out bool decided) is string fromHtml) return fromHtml;
            if (!decided && data.Contains(StandardDataFormats.WebLink)) return ImageName.FromPictureUrl((await data.GetWebLinkAsync()).OriginalString);
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[app] couldn't read a dropped picture's name: {ex.GetType().Name}: {ex.Message}");
        }
        return null;
    }

    // A dropped picture comes in whatever form the app had it (often a
    // bitmap): stored and sent as PNG, as a copied one is.
    private static async Task<byte[]> ToPngAsync(IRandomAccessStream source)
    {
        var decoder = await BitmapDecoder.CreateAsync(source);
        using var pixels = await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
        using var output = new InMemoryRandomAccessStream();
        var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId, output);
        encoder.SetSoftwareBitmap(pixels);
        await encoder.FlushAsync();
        output.Seek(0);
        using var bytes = new MemoryStream();
        await output.AsStreamForRead().CopyToAsync(bytes);
        return bytes.ToArray();
    }
}
