using System.ComponentModel;
using ClipboardDaemon.Engine;
using ClipboardDaemon.Storage;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace ClipLink;

public abstract class Observable : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;

    protected void Raise(params string[] names)
    {
        foreach (string name in names) PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
    }
}

// One card on the Synced page. Kept (and updated) for as long as its entry
// is in history, so its thumbnail is decoded once.
public sealed class HistoryCard : Observable
{
    public HistoryCard(HistoryItem item)
    {
        Item = item;
    }

    public HistoryItem Item { get; private set; }

    public string Key => Item.Key;
    public bool IsText => Item.Type == "text";
    public bool IsImage => Item.Type == "image";
    public bool IsFile => Item.Type == "file";
    public bool IsLink => IsText && LooksLikeLink(Item.TextPreview);

    // Shown as a picture: an image entry, or a file whose name says it's one
    // (a photo from a phone arrives as a file). By the name alone - never by
    // whether the bytes are here yet: a card's template is picked once, so a
    // file whose bytes arrive later must not need another.
    public bool IsPicture => IsImage || (IsFile && ImageFiles.IsImageName(Item.FileName));

    // A picture file with no picture to show - its bytes haven't arrived, or
    // they won't decode (a HEIC without the codec, a corrupt or huge file) -
    // is a file like any other: its name is all there is of it.
    public bool ShowsFileName => IsFile && IsPicture && (!Item.IsAvailable || thumbnailFailed);
    public bool ShowsPicture => IsPicture && !ShowsFileName;

    public string KindText => IsLink ? "Link" : IsText ? "Text" : ShowsPicture ? "Image" : IsFile ? "File" : "Item";

    public Symbol KindSymbol => IsLink ? Symbol.Link
        : IsText ? Symbol.Font
        : ShowsPicture ? Symbol.Pictures
        : IsFile ? Symbol.Document
        : Symbol.Help;

    // Names come from other devices: only ever through DeviceLabel.Of.
    public string Source => Item.FromThisDevice ? "This PC" : DeviceLabel.Of(Item.DeviceId, Item.DeviceName);

    public string When => Format.When(Item.TimestampUtc, DateTime.UtcNow);
    public string WhenBrief => Format.Brief(Item.TimestampUtc, DateTime.UtcNow);
    public string WhenExactly => Format.Exactly(Item.TimestampUtc);

    // "Text  ·  5 min ago  ·  Pixel 8": what the list card's top line says.
    public string Summary => $"{KindText}  ·  {When}  ·  {Source}";

    // The text as sent (untrusted, shown as plain text only), without the
    // blank lines around it.
    public string? Text => IsText ? Item.TextPreview?.Trim() : IsFile || IsImage ? null
        : "This kind of item can't be shown on Windows yet.";

    // What a card shows: at most its first lines (four in the list, ten in
    // the grid), with "…" when there's more. (The card cuts wrapped lines
    // off with an ellipsis by itself, but not the line after a line break -
    // a shopping list would just stop.) Selecting the card shows all of it.
    public string? PreviewText => FirstLines(4);
    public string? GridPreviewText => FirstLines(10);

    private string? FirstLines(int count)
    {
        if (Text is not { } text) return null;
        string[] lines = text.ReplaceLineEndings("\n").Split('\n');
        return lines.Length <= count ? text : string.Join('\n', lines[..count]).TrimEnd() + " …";
    }

    public string FileName => string.IsNullOrWhiteSpace(Item.FileName) ? "File" : Item.FileName!;

    public string FileDetail => !Item.IsAvailable ? "Not received yet"
        : Item.SizeBytes is long size ? Format.Size(size) : "";

    private ImageSource? thumbnail;
    // Decoded off the UI thread once the card exists; null until then.
    public ImageSource? Thumbnail
    {
        get => thumbnail;
        set
        {
            thumbnail = value;
            Raise(nameof(Thumbnail), nameof(HasThumbnail), nameof(ShowsTileName), nameof(ShowsPlaceholder), nameof(ImageDetail), nameof(ThumbnailWidth), nameof(ThumbnailHeight), nameof(AspectRatio));
        }
    }

    public bool HasThumbnail => thumbnail != null;

    // A tile in the Files & media strip: the picture, or (no picture yet, or
    // a file) its icon and name.
    public bool ShowsTileName => thumbnail == null;
    public Symbol TileSymbol => ShowsPicture ? PlaceholderSymbol : Symbol.Document;
    // The gray box standing in for the picture, while it decodes or if it
    // can't be (not for a file that is shown as one: its name takes the place).
    public bool ShowsPlaceholder => thumbnail == null && !ShowsFileName;

    private bool thumbnailFailed;
    public bool ThumbnailFailed
    {
        get => thumbnailFailed;
        set
        {
            thumbnailFailed = value;
            Raise(nameof(ThumbnailFailed), nameof(PlaceholderSymbol), nameof(ImageDetail), nameof(ShowsFileName), nameof(ShowsPicture), nameof(ShowsPlaceholder),
                nameof(KindText), nameof(KindSymbol), nameof(Summary), nameof(AutomationName), nameof(TileSymbol));
        }
    }

    public Symbol PlaceholderSymbol => thumbnailFailed ? Symbol.Cancel : Symbol.Pictures;

    public bool ThumbnailRequested { get; set; }

    public int PixelWidth { get; set; }
    public int PixelHeight { get; set; }

    // The thumbnail's size on the card: fitted into 320 x 180, never
    // enlarged past its own pixel size.
    private const double ThumbnailBoxWidth = 320, ThumbnailBoxHeight = 180;
    private double Scale => PixelWidth <= 0 || PixelHeight <= 0 ? 0
        : Math.Min(1, Math.Min(ThumbnailBoxWidth / PixelWidth, ThumbnailBoxHeight / PixelHeight));
    public double ThumbnailWidth => Math.Max(24, Math.Round(PixelWidth * Scale));
    public double ThumbnailHeight => Math.Max(24, Math.Round(PixelHeight * Scale));

    // Height over width, for the grid's full-width thumbnail (0 until known).
    public double AspectRatio => PixelWidth <= 0 || PixelHeight <= 0 ? 0 : (double)PixelHeight / PixelWidth;

    public string ImageDetail
    {
        get
        {
            if (ThumbnailFailed) return "This image couldn't be shown";
            string size = Item.SizeBytes is long bytes ? Format.Size(bytes) : "";
            return PixelWidth > 0 ? $"{PixelWidth} × {PixelHeight} · {size}" : size;
        }
    }

    // ---- a stack ------------------------------------------------------------
    // Several cards that arrived together in one history batch are one card
    // with this one in front and StackHidden more behind it (see
    // BatchGrouping). Set by EngineHost every time the history is read; a
    // card that is not the front of a stack has none.

    // The room a stacked card needs below its content: a row for the handle
    // inside it, and a tail under it where the layers peek out and the
    // handle's touch target (44 high) reaches down to.
    public const double StackHandleRow = 20, StackTail = 24;

    public string? StackBatchId { get; private set; }
    public int StackHidden { get; private set; }
    public bool IsStacked => StackHidden > 0;
    // Layers peeking out behind the card: one for a stack of two, else two.
    public int StackLayers => Math.Min(2, StackHidden);
    // (Also the inset of the card's list item's ring, fills and focus ring,
    // and what its bottom corners are rounder by: CardContainer.xaml.)
    public Thickness StackCardMargin => new(0, 0, 0, IsStacked ? StackTail : 0);
    public CornerRadius StackItemCornerRadius => IsStacked
        ? new(CardRadius, CardRadius, CardRadius + StackTail / 2, CardRadius + StackTail / 2)
        : new(CardRadius);
    // A card's corners: ControlCornerRadius, as CardBorder has them.
    private const double CardRadius = 4;
    public double StackHandleHeight => IsStacked ? StackHandleRow : 0;
    public string StackBadge => StackText.Badge(StackHidden);
    public string StackHandleName => StackText.ExpandName(StackHidden);

    public void SetStack(string? batchId, int hidden)
    {
        if (StackBatchId == batchId && StackHidden == hidden) return;
        StackBatchId = batchId;
        StackHidden = hidden;
        Raise(nameof(StackBatchId), nameof(StackHidden), nameof(IsStacked), nameof(StackLayers), nameof(StackCardMargin), nameof(StackItemCornerRadius),
            nameof(StackHandleHeight), nameof(StackBadge), nameof(StackHandleName));
    }

    // What the card does when it first shows up (SyncedPage.PlayPlannedMotions):
    // a new item or stack grows in from small; an item that comes out of a stack that
    // was opened (index = its place among them) flies out of it. Valid
    // for a short while only, so a card that is made while another page is
    // showing doesn't animate when that page is left much later.
    public enum Motion { None, Appear, Reveal }

    private Motion plannedMotion;
    private int plannedIndex;
    private long plannedUntil;

    public void PlanMotion(Motion motion, int index = 0)
    {
        plannedMotion = motion;
        plannedIndex = index;
        plannedUntil = Environment.TickCount64 + 3000;
    }

    public bool HasPlannedMotion => plannedMotion != Motion.None && Environment.TickCount64 <= plannedUntil;

    public (Motion Motion, int Index) TakeMotion()
    {
        var taken = Environment.TickCount64 <= plannedUntil ? (plannedMotion, plannedIndex) : (Motion.None, 0);
        plannedMotion = Motion.None;
        return taken;
    }

    // ---- a file arriving ------------------------------------------------------
    // While a file's bytes arrive (EngineHost.ApplyTransfers, about 4 times a
    // second): one thin bar where the card's size line was, with the speed
    // above its left end and how far along above its right end - a
    // percentage on the card, "124 of 290 MB" in the full view
    // (TransferDetailRight). When the file is in, the bar fills, fades and
    // the size line is back. A transfer that broke off, or a file nobody
    // connected has, gets a few plain words instead of the numbers. Only these
    // properties change meanwhile: the list is never rebuilt for progress.

    private bool showsTransfer;
    private double transferFraction;
    private bool transferShowsBar;
    private string transferLeft = "", transferRight = "", transferDetailRight = "";
    private double transferOpacity = 1;
    private long transferTotal;
    private bool finishing;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? finishTimer;

    // How long a full bar stays before it fades, and how long it fades
    // (TransferOpacity's transition in the templates).
    private const int FullHoldMs = 300, FadeMs = 250;

    // Only a file bigger than this (100 MB) gets a bar while it arrives: a
    // smaller one is in within seconds, and a bar flashing up for every file
    // is noise. The words for a file that can't come (no sender, retrying)
    // are shown whatever its size.
    internal const long BarMinBytes = 100L * 1024 * 1024;

    public bool ShowsTransfer => showsTransfer;
    public bool ShowsFileDetail => !showsTransfer;
    public double TransferFraction => transferFraction;
    public bool TransferShowsBar => transferShowsBar;
    public string TransferLeft => transferLeft;
    public string TransferRight => transferRight;
    public string TransferDetailRight => transferDetailRight;
    public double TransferOpacity => transferOpacity;
    public string TransferAutomationName => string.Join(", ", new[] { transferLeft, transferDetailRight }.Where(part => part.Length > 0));

    // Where this card's file stands: transfer is what GetTransfers says about
    // it (null: nothing), speed how fast it has been arriving, now the clock
    // speed was fed with.
    public void ShowTransfer(IncomingTransfer? transfer, TransferSpeed? speed, long now)
    {
        if (finishing)
        {
            // Filling and fading: only a new stream of it interrupts that.
            if (transfer?.Phase != TransferPhase.Receiving) return;
            StopFinish();
        }
        switch (transfer?.Phase)
        {
            case TransferPhase.Receiving:
                long received = transfer.Received;
                long total = transfer.Total ?? (Item.SizeBytes is long size and > 0 ? size : 0);
                // A bar only for a big file (see BarMinBytes); a size not
                // known counts as small.
                if (total <= BarMinBytes)
                {
                    if (showsTransfer) HideTransfer();
                    break;
                }
                transferTotal = total;
                string left = speed?.IsStalled(now) == true ? TransferText.Stalled
                    : speed?.BytesPerSecond(now) is double bytesPerSecond ? TransferText.Speed(bytesPerSecond)
                    : "";
                SetTransfer(true, total > 0 ? (double)received / total : 0, true, left,
                    total > 0 ? TransferText.Percent(received, total) : TransferText.Size(received),
                    total > 0 ? TransferText.OfTotal(received, total) : TransferText.Size(received));
                break;
            case TransferPhase.Retrying when !Item.IsAvailable:
                SetTransfer(true, 0, false, TransferText.Retrying, "", "");
                break;
            case TransferPhase.NoSender when !Item.IsAvailable:
                SetTransfer(true, 0, false, TransferText.NoSender, "", "");
                break;
            case TransferPhase.Done when showsTransfer && transferShowsBar:
                BeginFinish();
                break;
            case TransferPhase.Done:
                // Never seen arriving here (or last seen failing): nothing to finish.
                if (showsTransfer) HideTransfer();
                break;
            default:
                if (showsTransfer) HideTransfer();
                break;
        }
    }

    // The bar fills, stays a moment, fades, and the size line is back.
    // Straight to the size line, after the moment, with animations off.
    private void BeginFinish()
    {
        finishing = true;
        string right = transferTotal > 0 ? TransferText.Percent(transferTotal, transferTotal, done: true) : transferRight;
        string detailRight = transferTotal > 0 ? TransferText.OfTotal(transferTotal, transferTotal) : transferDetailRight;
        SetTransfer(true, 1, true, transferLeft, right, detailRight);
        After(FullHoldMs, () =>
        {
            if (!MotionPreference.Enabled)
            {
                HideTransfer();
                return;
            }
            transferOpacity = 0;
            Raise(nameof(TransferOpacity));
            After(FadeMs, HideTransfer);
        });
    }

    private void HideTransfer()
    {
        StopFinish();
        SetTransfer(false, 0, false, "", "", "");
        if (transferOpacity != 1)
        {
            // (Hidden by now: the transition back to 1 isn't seen.)
            transferOpacity = 1;
            Raise(nameof(TransferOpacity));
        }
    }

    private void StopFinish()
    {
        finishing = false;
        finishTimer?.Stop();
        if (transferOpacity != 1)
        {
            transferOpacity = 1;
            Raise(nameof(TransferOpacity));
        }
    }

    private void After(int ms, Action then)
    {
        finishTimer ??= Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread().CreateTimer();
        finishTimer.Stop();
        finishTimer.IsRepeating = false;
        finishTimer.Interval = TimeSpan.FromMilliseconds(ms);
        finishTimer.Tick -= OnFinishTick;
        finishStep = then;
        finishTimer.Tick += OnFinishTick;
        finishTimer.Start();
    }

    private Action? finishStep;

    private void OnFinishTick(Microsoft.UI.Dispatching.DispatcherQueueTimer sender, object args)
    {
        sender.Stop();
        var step = finishStep;
        finishStep = null;
        step?.Invoke();
    }

    // Raises only what changed.
    private void SetTransfer(bool shows, double fraction, bool showsBar, string left, string right, string detailRight)
    {
        var changed = new List<string>(8);
        if (shows != showsTransfer)
        {
            showsTransfer = shows;
            changed.Add(nameof(ShowsTransfer));
            changed.Add(nameof(ShowsFileDetail));
        }
        if (fraction != transferFraction)
        {
            transferFraction = fraction;
            changed.Add(nameof(TransferFraction));
        }
        if (showsBar != transferShowsBar)
        {
            transferShowsBar = showsBar;
            changed.Add(nameof(TransferShowsBar));
        }
        if (left != transferLeft)
        {
            transferLeft = left;
            changed.Add(nameof(TransferLeft));
        }
        if (right != transferRight)
        {
            transferRight = right;
            changed.Add(nameof(TransferRight));
        }
        if (detailRight != transferDetailRight)
        {
            transferDetailRight = detailRight;
            changed.Add(nameof(TransferDetailRight));
        }
        if (changed.Count == 0) return;
        changed.Add(nameof(TransferAutomationName));
        Raise(changed.ToArray());
    }

    // The properties above: none of them changes what the full view shows
    // besides its own bar (SyncedPage skips them).
    public static bool IsTransferProperty(string? name) => name is nameof(ShowsTransfer) or nameof(ShowsFileDetail) or nameof(TransferFraction)
        or nameof(TransferShowsBar) or nameof(TransferLeft) or nameof(TransferRight) or nameof(TransferDetailRight) or nameof(TransferOpacity)
        or nameof(TransferAutomationName);

    public bool CanCopy => IsText || IsImage || (IsFile && Item.IsAvailable);
    public bool CanOpen => IsImage || (IsFile && Item.IsAvailable);

    // A file whose bytes haven't all arrived: shown greyed, and does nothing
    // until they have.
    public bool IsReceiving => IsFile && !Item.IsAvailable;

    // ClipLink put this item on the clipboard, and nothing newer has come
    // since (EngineHost.MarkCurrent, CurrentClip).
    private bool isCurrent;
    public bool IsCurrent
    {
        get => isCurrent;
        set
        {
            if (isCurrent == value) return;
            isCurrent = value;
            Raise(nameof(IsCurrent));
        }
    }

    // The device it came from, as the navigation pane draws it.
    public string SourceGlyph => DeviceGlyphs.For(Item.FromThisDevice);

    // What a screen reader says for the card: what, from where, when - and
    // enough of the item to tell it apart from the others.
    public string AutomationName
    {
        get
        {
            string? what = IsFile ? FileName : IsText ? Text : null;
            if (what != null)
            {
                what = string.Join(' ', what.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
                if (what.Length > 120) what = what[..(char.IsHighSurrogate(what[119]) ? 119 : 120)] + "…";
            }
            return $"{KindText} from {Source}, {When}{(string.IsNullOrEmpty(what) ? "" : $": {what}")}";
        }
    }

    // Under the full view's title: where it's from and exactly when.
    public string Origin => $"{(Item.FromThisDevice ? "Copied on this PC" : $"From {Source}")} · {WhenExactly}";

    public void Update(HistoryItem item)
    {
        if (item == Item) return;
        Item = item;
        Raise(nameof(Item), nameof(Source), nameof(Summary), nameof(Text), nameof(PreviewText), nameof(GridPreviewText), nameof(FileName), nameof(FileDetail), nameof(ImageDetail),
            nameof(ShowsFileName), nameof(ShowsPicture), nameof(ShowsPlaceholder), nameof(KindText), nameof(KindSymbol),
            nameof(CanCopy), nameof(CanOpen), nameof(IsReceiving), nameof(SourceGlyph), nameof(AutomationName), nameof(Origin), nameof(TileSymbol));
    }

    // The relative time moved on.
    public void Tick() => Raise(nameof(When), nameof(WhenBrief), nameof(Summary), nameof(AutomationName));

    // What UI Automation calls the list item.
    public override string ToString() => AutomationName;

    private static bool LooksLikeLink(string? text)
    {
        string trimmed = text?.Trim() ?? "";
        return trimmed.Length > 0 && !trimmed.Any(char.IsWhiteSpace)
            && Uri.TryCreate(trimmed, UriKind.Absolute, out var uri)
            && (uri.Scheme == Uri.UriSchemeHttp || uri.Scheme == Uri.UriSchemeHttps);
    }
}

// One row on the Devices page.
public sealed class DeviceRow : Observable
{
    public DeviceRow(DeviceListing listing)
    {
        Listing = listing;
    }

    public DeviceListing Listing { get; private set; }

    public string PublicKey => Listing.PublicKey;
    public bool Trusted => Listing.Trusted;
    public bool Connected => Listing.Connected;
    // Blocked here: no request from it is shown and it is never dialled. It
    // stays listed, on its own dark gray card, so it can be unblocked.
    public bool Blocked => Listing.Blocked;
    // Trust is offered for a device that is neither trusted nor blocked.
    public bool CanTrust => !Listing.Trusted && !Listing.Blocked;

    // A blocked card is dark gray in either theme; its text follows (a dark
    // subtree gets light text), so it stays readable in the light theme too.
    public Microsoft.UI.Xaml.ElementTheme CardTheme => Listing.Blocked
        ? Microsoft.UI.Xaml.ElementTheme.Dark
        : Microsoft.UI.Xaml.ElementTheme.Default;

    public string Title => DeviceLabel.Of(Listing.PublicKey, Listing.Name);

    public string Status => Listing.Blocked ? "Blocked"
        : Listing.Trusted
            ? (Listing.Connected ? "Connected" : Listing.Waiting ? "Waiting for it to accept" : "Not connected")
            : "Not paired";

    // Second line: the status, then the ONE address the live connection runs
    // over (only while there is one). Every address the device is known at is
    // on its detail view, a click away.
    public string Details => string.IsNullOrEmpty(Listing.ConnectedAddress)
        ? Status
        : $"{Status} · {Listing.ConnectedAddress}";

    // Every address it is known at, and which one is in use.
    public IReadOnlyList<string> Addresses => Listing.Addresses;
    public string? ConnectedAddress => Listing.ConnectedAddress;
    // Linked over Bluetooth: the row shows an icon where the address goes.
    public bool OverBluetooth => Listing.Connected && Listing.OverBluetooth;

    // Its fingerprint: what that device shows for itself (never its full id).
    public string FingerprintToolTip => $"Fingerprint: {DeviceLabel.Fingerprint(Listing.PublicKey)}";

    public string AutomationName => OverBluetooth ? $"{Title}, {Details}, Bluetooth" : $"{Title}, {Details}";

    public string RemoveLabel => $"Remove {Title}";
    public string TrustLabel => $"Trust {Title}";
    public string PairLabel => $"Pair with {Title}";
    public string MoreLabel => $"More options for {Title}";
    public string OpenLabel => $"Open details for {Title}";

    public override string ToString() => AutomationName;

    public void Update(DeviceListing listing)
    {
        if (listing.PublicKey == Listing.PublicKey && listing.Name == Listing.Name && listing.Trusted == Listing.Trusted
            && listing.Connected == Listing.Connected && listing.OverBluetooth == Listing.OverBluetooth
            && listing.Blocked == Listing.Blocked && listing.ConnectedAddress == Listing.ConnectedAddress
            && listing.Addresses.SequenceEqual(Listing.Addresses))
        {
            return;
        }
        Listing = listing;
        Raise(nameof(Listing), nameof(Trusted), nameof(Connected), nameof(Blocked), nameof(CanTrust), nameof(CardTheme), nameof(Title),
            nameof(Status), nameof(Details), nameof(Addresses), nameof(ConnectedAddress), nameof(OverBluetooth), nameof(AutomationName),
            nameof(FingerprintToolTip), nameof(RemoveLabel), nameof(TrustLabel), nameof(PairLabel), nameof(MoreLabel), nameof(OpenLabel));
    }
}
