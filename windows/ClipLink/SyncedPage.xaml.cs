using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Numerics;
using System.Runtime.InteropServices;
using ClipboardDaemon.Engine;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Windows.ApplicationModel.DataTransfer;

namespace ClipLink;

// The synced history - what just arrived on top, then newest first - from
// every paired device and this PC, or the one device picked in the navigation
// pane: pictures and files in the Files & media strip, the rest as cards in a
// list or a grid, as on the phones.
// Copy / Open / Delete on each; selecting a card shows it in full (all of
// its text, the image as big as fits), as tapping one does on the phones: in
// place on a narrow window, in the preview pane beside the cards on a wide
// one (SyncedPage.Wide.cs).
public sealed partial class SyncedPage : Page, IGoesBack
{
    private readonly EngineHost host = App.Host;
    // The card shown in full, if any.
    private HistoryCard? detail;
    private bool cardsScrollingOff;

    // A text is shown in full up to this long (Copy copies all of it).
    private const int MaxDetailChars = 100_000;

    public SyncedPage()
    {
        InitializeComponent();
        SetUpPaneDivider();
        // The strip and the cards zoom away and back as one: they scroll as one.
        zoom = new CardZoom(DetailZoom, DetailView, ListScroller, ListBackdrop, DetailCover, FlyingPicture)
        {
            ListTop = () => ListContent.Padding.Top,
        };
        Cards.ItemsSource = host.History;
        EngineBanner.Track(StatusBanner, host);
        WheelScroll.Attach(DetailView);
        // Deleted (here or by "Clear synced history"), trimmed away or
        // filtered out while it's open: back to the list (or, wide, the newest).
        host.History.CollectionChanged += (_, _) =>
        {
            OnShownCardsChanged();
            UpdateClipsHeading();
            motionPending = true;
        };
        host.Media.CollectionChanged += (_, _) =>
        {
            OnShownCardsChanged();
            UpdateClipsHeading();
        };
        SizeChanged += (_, _) => ApplyLayout();
        WheelScroll.Attach(ListScroller, MediaTiles);
        FollowListForHeaderBackdrop();
        Cards.LayoutUpdated += PlayPlannedMotions;
        AttachDragOut();
        // A drag that ended without a drop or a leave (it happens): the hint
        // goes once the pointer moves over the page again.
        AddHandler(PointerMovedEvent, new PointerEventHandler((_, _) => ShowDropHint(false)), true);
        // Let go before a drag got going (see StartDrag). Once it has, Windows
        // has the pointer: this page hears nothing more of it.
        AddHandler(PointerReleasedEvent, new PointerEventHandler((_, _) => releasedWhileStarting = true), true);
        // Items are about to be added to the cards (a stack arriving, or one
        // opened): the ones already there glide to their new places.
        host.CardsWillShift += BeginLayoutGlide;
        // Navigated to another page: back to the cards for next time.
        Unloaded += (_, _) =>
        {
            LeavePage();
            zoom.Finish(); // one still closing
            ShowDropHint(false);
        };
        Loaded += (_, _) =>
        {
            ApplyLayout();
            if (!cardsScrollingOff) cardsScrollingOff = TurnOffCardsScrolling();
            FitToHeader();
        };
        ShowAsGrid(App.Settings.SyncedGridView);
        UpdateClipsHeading();
    }

    // Escape, Alt+Left, a keyboard's Back key or the mouse's back button:
    // from one item open in place back to the cards.
    public bool GoBack()
    {
        if (detail == null || wide) return false;
        ShowList(animate: true);
        return true;
    }

    // From the tray flyout: the item shown in full (wide: in the pane;
    // narrow: zoomed open in place), once the page is laid out.
    internal void Reveal(HistoryCard card)
    {
        if (!IsShown(card)) return;
        if (IsLoaded && XamlRoot != null)
        {
            ApplyLayout();
            ShowDetail(card);
            return;
        }
        void OnLoaded(object sender, RoutedEventArgs e)
        {
            Loaded -= OnLoaded;
            DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => Reveal(card));
        }
        Loaded += OnLoaded;
    }

    private void Back_Invoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args) => args.Handled = GoBack();

    private void Page_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        if (e.GetCurrentPoint(this).Properties.IsXButton1Pressed) e.Handled = GoBack();
    }

    // ---- list or grid ----------------------------------------------------------

    // The narrowest a grid card gets: its content, and along its bottom the
    // kind, when and from where (cut short if need be), and two buttons: two
    // columns beside the preview pane in a 1100 epx window.
    private const double GridCardMinWidth = 200;

    private void ShowAsGrid(bool grid)
    {
        // The list is at most as wide as the other pages' content; the grid
        // takes as many columns as fit.
        Cards.Layout = grid
            ? new MasonryLayout { MinColumnWidth = GridCardMinWidth, Spacing = 12 }
            : new MasonryLayout { MaxColumns = 1, Spacing = 8, MaxWidth = (double)Application.Current.Resources["PageMaxWidth"] };
        Cards.ItemTemplate = (DataTemplate)Resources[grid ? "GridCard" : "ListCard"];
        ViewSwitch.SelectedIndex = grid ? 1 : 0;
    }

    private void ViewSwitch_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        bool grid = ViewSwitch.SelectedIndex == 1;
        if (ViewSwitch.SelectedIndex < 0 || Cards.ItemTemplate == Resources[grid ? "GridCard" : "ListCard"]) return;
        // An item still zooming back is put away first: the card it was
        // landing on is about to be laid out somewhere else.
        zoom.Finish();
        ShowAsGrid(grid);
        App.Settings.SyncedGridView = grid;
        App.Settings.Save();
    }

    // The grid's thumbnail: as wide as the card, as high as the image is, so
    // the whole picture shows. One taller than 3 times its width gets a box
    // of that height and is fitted into it, never cropped.
    private const double MaxThumbRatio = 3;

    private void GridThumb_SizeChanged(object sender, SizeChangedEventArgs e)
    {
        if (sender is not Border { DataContext: HistoryCard { AspectRatio: > 0 } card } border) return;
        // (The border's 1 px line is outside the picture, on both sides.)
        double inner = Math.Max(0, e.NewSize.Width - 2);
        double height = Math.Round(inner * Math.Min(card.AspectRatio, MaxThumbRatio)) + 2;
        if (double.IsNaN(border.Height) || Math.Abs(border.Height - height) > 0.5) border.Height = height;
    }

    private static HistoryCard? CardOf(object sender) =>
        sender is FrameworkElement el ? el.Tag as HistoryCard ?? el.DataContext as HistoryCard : null;

    // ---- a card -------------------------------------------------------------

    // When a card's button last ran. The click (or Enter / Space) on a button
    // inside a card also reaches the card, which reports it as the card being
    // invoked - and Copy must not then open the item as well.
    // (Null until one has: a long.MinValue start would overflow the age sum.)
    private long? actionTick;

    // A click on the card itself, or Enter / Space on it. Waits a moment for a
    // button's own Click, which may come either side of this.
    private void Cards_ItemInvoked(ItemsView sender, ItemsViewItemInvokedEventArgs args)
    {
        if (args.InvokedItem is not HistoryCard card) return;
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Normal, () =>
        {
            // The release that ended a drag still starting (once: a click after it opens the card).
            if (dragging && dragReleaseUnseen)
            {
                dragReleaseUnseen = false;
                return;
            }
            if (!ActionJustRan) ShowDetail(card);
        });
    }

    private void ActionClicked() => actionTick = Environment.TickCount64;

    // A button, a drag or a stack's handle just had the click.
    private bool ActionJustRan => actionTick is long tick && Environment.TickCount64 - tick <= 500;

    // Wide, a click on a card picks it (the list selects): the pane shows it.
    // (A click invokes an item only while the list doesn't select, narrow.)
    private void Cards_SelectionChanged(ItemsView sender, ItemsViewSelectionChangedEventArgs args)
    {
        if (wide && Cards.SelectedItem is HistoryCard card && card != detail) ShowInPane(card, picked: true);
    }

    // Right-click or Shift+F10 on a card - the mobile apps' long-press menu.
    private void Cards_ContextRequested(UIElement sender, ContextRequestedEventArgs args)
    {
        DependencyObject? at = args.OriginalSource as DependencyObject;
        HistoryCard? card = null;
        while (at != null && card == null)
        {
            card = (at as FrameworkElement)?.DataContext as HistoryCard;
            at = VisualTreeHelper.GetParent(at);
        }
        if (card == null) return;

        var flyout = new MenuFlyout();
        flyout.Items.Add(MenuItem("View", Symbol.View, () => ShowDetail(card)));
        if (card.CanCopy) flyout.Items.Add(MenuItem("Copy", Symbol.Copy, () => Copy(card)));
        if (card.CanOpen)
        {
            flyout.Items.Add(MenuItem("Open", Symbol.OpenFile, () => _ = OpenAsync(card, showInFolder: false)));
            flyout.Items.Add(MenuItem("Show in folder", Symbol.Folder, () => _ = OpenAsync(card, showInFolder: true)));
        }
        flyout.Items.Add(new MenuFlyoutSeparator());
        flyout.Items.Add(MenuItem("Delete", Symbol.Delete, () => _ = DeleteAsync(card)));

        if (args.TryGetPosition(sender, out var position)) flyout.ShowAt(sender, new FlyoutShowOptions { Position = position });
        else flyout.ShowAt((FrameworkElement)sender);
        args.Handled = true;
    }

    private static MenuFlyoutItem MenuItem(string text, Symbol symbol, Action click)
    {
        var item = new MenuFlyoutItem { Text = text, Icon = new SymbolIcon(symbol) };
        item.Click += (_, _) => click();
        return item;
    }

    // A tile in the Files & media strip: shown in full, as a card is (not
    // when the press was the start of dragging it out).
    private void Tile_Click(object sender, RoutedEventArgs e)
    {
        if (!ActionJustRan && CardOf(sender) is { } card) ShowDetail(card);
    }

    private void Copy_Click(object sender, RoutedEventArgs e)
    {
        ActionClicked();
        if (CardOf(sender) is { } card) Copy(card);
    }

    private async void Open_Click(object sender, RoutedEventArgs e)
    {
        ActionClicked();
        if (CardOf(sender) is { } card) await OpenAsync(card, showInFolder: false);
    }

    private async void Delete_Click(object sender, RoutedEventArgs e)
    {
        ActionClicked();
        if (CardOf(sender) is { } card) await DeleteAsync(card);
    }

    // ---- stacks ------------------------------------------------------------------

    // The stack card the user opened: the cards that come out of it fly out
    // of its place.
    private FrameworkElement? revealAnchor;

    // A press or click on a stack's handle: it is not a click on the card
    // under it, which would show the item in full.
    internal void StackTouched() => ActionClicked();

    // Opens a stack (the adornment's handle was dragged down or clicked).
    internal void StackExpand(HistoryCard card, FrameworkElement? container)
    {
        ActionClicked();
        if (card.StackBatchId is not { } batch) return;
        revealAnchor = container;
        host.ExpandBatch(batch);
    }

    // The most that a card flies, however far its place is from the stack's
    // (dp): from the stack's side, not from across the window.
    private const double MaxFlight = 140;

    // True from a change to the cards until the cards that move in have been
    // found and started.
    private bool motionPending;

    // After a layout pass: a card that is new on the page, because a stack
    // was shown or opened, moves in. Found by its place in the list rather
    // than by its element being loaded: the list reuses elements, and sizes
    // and places are known only once it has laid them out.
    private void PlayPlannedMotions(object? sender, object e)
    {
        if (!motionPending || FindRepeater(Cards) is not { } repeater) return;
        var waiting = false;
        for (int i = 0; i < host.History.Count; i++)
        {
            var card = host.History[i];
            if (!card.HasPlannedMotion) continue;
            if (repeater.TryGetElement(i) is not FrameworkElement { ActualWidth: > 0 } element)
            {
                waiting = true; // not laid out yet (or the page isn't showing)
                continue;
            }
            var (motion, index) = card.TakeMotion();
            try
            {
                if (!MotionPreference.Enabled) FadeIn(element, 0, 120);
                else if (motion == HistoryCard.Motion.Appear) ScaleIn(element);
                else FlyOut(element, index);
            }
            catch (Exception ex)
            {
                // Only the movement is lost.
                Console.WriteLine($"[app] card animation failed: {ex.Message}");
            }
        }
        motionPending = waiting;
    }

    private static void FadeIn(UIElement element, int delayMs, int durationMs)
    {
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var fade = visual.Compositor.CreateScalarKeyFrameAnimation();
        fade.InsertKeyFrame(0f, 0f);
        fade.InsertKeyFrame(1f, 1f);
        fade.Duration = TimeSpan.FromMilliseconds(durationMs);
        fade.DelayTime = TimeSpan.FromMilliseconds(delayMs);
        fade.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
        visual.StartAnimation("Opacity", fade);
    }

    // A new item, or a new stack (one card however many items are in it):
    // it fades in and grows from small with a spring, as on the phones,
    // while the cards around it glide aside (BeginLayoutGlide).
    private static void ScaleIn(FrameworkElement element)
    {
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var compositor = visual.Compositor;
        visual.CenterPoint = new Vector3((float)element.ActualWidth / 2, (float)element.ActualHeight / 2, 0);
        FadeIn(element, 0, 200);
        var scale = compositor.CreateSpringVector3Animation();
        scale.InitialValue = new Vector3(0.6f, 0.6f, 1f);
        scale.FinalValue = Vector3.One;
        scale.DampingRatio = 0.85f;
        scale.Period = TimeSpan.FromMilliseconds(48);
        visual.StartAnimation("Scale", scale);
    }

    // A card coming out of an opened stack: from the stack's place, to its
    // own with a spring, each 30 ms after the one before (all within 400 ms).
    private void FlyOut(FrameworkElement element, int index)
    {
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var compositor = visual.Compositor;
        int delay = Math.Min(30 * index, 400);

        var from = new Vector3(0, -24, 0);
        if (revealAnchor is { XamlRoot: not null } anchor)
        {
            // Where the stack is, as seen from here.
            var at = anchor.TransformToVisual(element).TransformPoint(new Windows.Foundation.Point(0, 0));
            var toStack = new Vector2((float)at.X, (float)at.Y);
            if (!float.IsNaN(toStack.X) && !float.IsNaN(toStack.Y) && toStack.Length() > 1)
            {
                if (toStack.Length() > MaxFlight) toStack *= (float)(MaxFlight / toStack.Length());
                from = new Vector3(toStack, 0);
            }
        }

        ElementCompositionPreview.SetIsTranslationEnabled(element, true);
        visual.CenterPoint = new Vector3((float)element.ActualWidth / 2, (float)element.ActualHeight / 2, 0);
        FadeIn(element, delay, 180);

        var move = compositor.CreateSpringVector3Animation();
        move.InitialValue = from;
        move.FinalValue = Vector3.Zero;
        move.DampingRatio = 0.72f;
        move.Period = TimeSpan.FromMilliseconds(55);
        move.DelayTime = TimeSpan.FromMilliseconds(delay);
        move.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
        visual.StartAnimation("Translation", move);

        var scale = compositor.CreateSpringVector3Animation();
        scale.InitialValue = new Vector3(0.94f, 0.94f, 1f);
        scale.FinalValue = Vector3.One;
        scale.DampingRatio = 0.8f;
        scale.Period = TimeSpan.FromMilliseconds(50);
        scale.DelayTime = TimeSpan.FromMilliseconds(delay);
        scale.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
        visual.StartAnimation("Scale", scale);
    }

    // For a moment, a card that is moved by the layout (the ones below a stack
    // that appears or opens) glides there instead of jumping. Only for a
    // moment: otherwise resizing the window would glide too.
    private readonly List<Visual> gliding = new();
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? glideTimer;

    private void BeginLayoutGlide()
    {
        if (!MotionPreference.Enabled || FindRepeater(Cards) is not { } repeater) return;
        try
        {
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(repeater); i++)
            {
                if (VisualTreeHelper.GetChild(repeater, i) is not UIElement child) continue;
                var visual = ElementCompositionPreview.GetElementVisual(child);
                var compositor = visual.Compositor;
                var move = compositor.CreateVector3KeyFrameAnimation();
                move.Target = "Offset";
                move.InsertExpressionKeyFrame(1f, "this.FinalValue", compositor.CreateCubicBezierEasingFunction(new Vector2(0.2f, 0), new Vector2(0, 1)));
                move.Duration = TimeSpan.FromMilliseconds(320);
                var animations = compositor.CreateImplicitAnimationCollection();
                animations["Offset"] = move;
                visual.ImplicitAnimations = animations;
                gliding.Add(visual);
            }
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[app] card glide failed: {ex.Message}");
            return;
        }
        glideTimer ??= DispatcherQueue.CreateTimer();
        glideTimer.Stop();
        glideTimer.Interval = TimeSpan.FromMilliseconds(1200);
        glideTimer.IsRepeating = false;
        glideTimer.Tick -= EndLayoutGlide;
        glideTimer.Tick += EndLayoutGlide;
        glideTimer.Start();
    }

    private void EndLayoutGlide(Microsoft.UI.Dispatching.DispatcherQueueTimer sender, object args)
    {
        foreach (var visual in gliding) visual.ImplicitAnimations = null;
        gliding.Clear();
        revealAnchor = null;
    }

    private static ItemsRepeater? FindRepeater(DependencyObject at)
    {
        if (at is ItemsRepeater repeater) return repeater;
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(at); i++)
        {
            if (FindRepeater(VisualTreeHelper.GetChild(at, i)) is { } found) return found;
        }
        return null;
    }

    // ---- one item in full ------------------------------------------------------

    private void ShowDetail(HistoryCard card)
    {
        if (wide)
        {
            ShowInPane(card, picked: true);
            return;
        }
        // Already open, or opening (a second click on it).
        if (detail == card) return;
        // A card still closing is put away at once: the cards take taps while
        // one closes, and the one tapped opens now.
        zoom.Finish();
        // The tapped card zooms into the full view (and back): where it is, is
        // taken now, while the list is still showing.
        var source = ZoomSourceOf(card);
        var cardsWere = CardZoom.LayoutOrigin(ListScroller);
        if (detail != null) detail.PropertyChanged -= Detail_PropertyChanged;
        detail = card;
        card.PropertyChanged += Detail_PropertyChanged;

        DetailOrigin.Text = card.Origin;
        ShowDetailContent(card);
        UpdateDetail();

        // The header is the item's at once (nothing slides in). The cards stay
        // on screen behind the card that grows, until the full view covers them.
        ListTitle.Visibility = ListSubtitle.Visibility = ViewSwitch.Visibility = Visibility.Collapsed;
        EmptyState.Visibility = Visibility.Collapsed;
        DetailTitle.Visibility = DetailOrigin.Visibility = DetailZoom.Visibility = Visibility.Visible;
        DetailView.ChangeView(null, 0, null, disableAnimation: true);
        if (source is not { } from || !ZoomIn(card, from, cardsWere)) ListScroller.Visibility = Visibility.Collapsed;
        // Keyboard users land on the first action.
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low,
            () => (DetailCopy.Visibility == Visibility.Visible ? DetailCopy : DetailDelete).Focus(FocusState.Programmatic));
    }

    // A picture file with no picture to show (its bytes haven't arrived, or
    // they won't decode) is shown as a file; UpdateDetail swaps the one for
    // the other as that changes.
    private void ShowDetailContent(HistoryCard card)
    {
        DetailTitle.ItemsSource = new[] { host.SyncedTitle, card.KindText };
        PaneKind.Text = card.KindText;
        bool picture = card.ShowsPicture;
        bool file = card.IsFile && !picture;
        DetailText.Visibility = picture || file ? Visibility.Collapsed : Visibility.Visible;
        DetailImage.Visibility = picture ? Visibility.Visible : Visibility.Collapsed;
        DetailFile.Visibility = file ? Visibility.Visible : Visibility.Collapsed;
        DetailFile.Content = file ? card : null;
        DetailText.Text = "";
        DetailImage.Source = null;
        if (picture)
        {
            _ = LoadDetailImageAsync(card);
        }
        else if (!file)
        {
            // All of it - the card only had the first 1000 characters.
            string text = card.IsText ? host.Engine.GetText(card.Key) ?? card.Text ?? "" : card.Text ?? "";
            DetailText.Text = text.Length > MaxDetailChars ? text[..MaxDetailChars] : text;
        }
    }

    // Back to the cards: the full view zooms back onto its card (toward the
    // middle, fading, when the card is not on screen; not at all when it is
    // the page being left or the item that was deleted). The cards are back at
    // once and take taps while it does: one tapped meanwhile opens at once.
    private void ShowList(bool animate = false)
    {
        if (detail is not { } card) return;
        bool zoomBack = animate && MotionPreference.Enabled && DetailZoom.ActualWidth > 0;
        // (Before the cards are shown: an open still running would put them away as it ends.)
        if (!zoomBack) zoom.Finish();
        card.PropertyChanged -= Detail_PropertyChanged;
        detail = null;
        var viewWas = CardZoom.LayoutOrigin(DetailZoom);

        ShowListChrome();
        if (zoomBack)
        {
            closingCard = card;
            zoom.Hold(PutDetailAway);
            ZoomBack(card, viewWas, retry: true);
        }
        else
        {
            PutDetailAway();
        }
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => Cards.Focus(FocusState.Programmatic));
    }

    // The page's own header, the strip and the cards, as the list shows them.
    private void ShowListChrome()
    {
        DetailTitle.Visibility = DetailOrigin.Visibility = Visibility.Collapsed;
        ListTitle.Visibility = ListSubtitle.Visibility = ViewSwitch.Visibility = ListScroller.Visibility = Visibility.Visible;
        CardZoom.Nudge(ListScroller, Vector2.Zero);
        EmptyState.Visibility = host.HistoryIsEmpty ? Visibility.Visible : Visibility.Collapsed;
    }

    // The full view gone, and what it showed let go.
    private void PutDetailAway()
    {
        closingCard = null;
        DetailZoom.Visibility = Visibility.Collapsed;
        DetailText.Text = "";
        DetailImage.Source = null;
        DetailFile.Content = null;
    }

    // ---- a card zooming into the full view, and back --------------------------------

    private CardZoom zoom = null!;
    // The card the full view is zooming back onto, until it is there.
    private HistoryCard? closingCard;

    private bool IsGrid => Cards.ItemTemplate == Resources["GridCard"];

    // The list's element for a card, if it has one on screen (the list only
    // makes elements for the cards near the view).
    private FrameworkElement? ElementOf(HistoryCard card)
    {
        if (FindRepeater(Cards) is not { } repeater) return null;
        int index = host.History.IndexOf(card);
        return index < 0 ? null : repeater.TryGetElement(index) as FrameworkElement;
    }

    // The tapped card, where it is in the window, and its picture if it shows
    // one. Null when there is nothing to zoom from (animations are off, the
    // card is not on screen).
    private (FrameworkElement Face, ZoomMorph.Rect At, FrameworkElement? Picture, ZoomMorph.Rect? PictureAt)? ZoomSourceOf(HistoryCard card)
    {
        if (!MotionPreference.Enabled || ElementOf(card) is not { } element) return null;
        var face = CardZoom.FindNamed(element, "CardFace") ?? element;
        if (CardZoom.WindowRect(face) is not { } at || !InView(at)) return null;
        var picture = card.ShowsPicture && card.HasThumbnail ? CardZoom.FindNamed(face, "CardPicture") : null;
        var pictureAt = CardZoom.WindowRect(picture);
        return (face, at, pictureAt != null ? picture : null, pictureAt);
    }

    // Starts the zoom out of the card, the full view now laid out over the
    // cards. False when there is none.
    private bool ZoomIn(HistoryCard card, (FrameworkElement Face, ZoomMorph.Rect At, FrameworkElement? Picture, ZoomMorph.Rect? PictureAt) from, Vector2 cardsWere)
    {
        try
        {
            // Laid out now (twice: the picture's height follows the view's,
            // set when that is first known), so where things are is known.
            UpdateLayout();
            UpdateLayout();
            var origin = CardZoom.LayoutOrigin(DetailZoom);
            // The cards stay where they were, though the header above them
            // may have changed height.
            CardZoom.Nudge(ListScroller, cardsWere - CardZoom.LayoutOrigin(ListScroller));
            var flight = FlightOf(card, from.Picture, from.PictureAt, origin, Vector2.Zero);
            var plan = new CardZoom.Plan(CardZoom.Relative(from.At, origin), from.Face, (from.Face as Border)?.Padding.Top ?? 0, Vector2.Zero, flight);
            bool zooming = zoom.Open(plan, () =>
            {
                // Covered by the full view now.
                ListScroller.Visibility = Visibility.Collapsed;
                CardZoom.Nudge(ListScroller, Vector2.Zero);
            });
            if (zooming) return true;
        }
        catch (Exception ex)
        {
            // Only the movement is lost.
            Console.WriteLine($"[app] card zoom failed: {ex.Message}");
        }
        CardZoom.Nudge(ListScroller, Vector2.Zero);
        return false;
    }

    // Shrinks the held full view back onto the card, once the cards have been
    // laid out again. viewWas: where the view was in the window before the
    // header changed back.
    private void ZoomBack(HistoryCard card, Vector2 viewWas, bool retry)
    {
        try
        {
            UpdateLayout();
            var origin = CardZoom.LayoutOrigin(DetailZoom);
            bool there = host.History.Contains(card);
            var element = there ? ElementOf(card) : null;
            if (element == null && there && retry)
            {
                // The list makes its elements once it knows what is in view: after this pass.
                DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
                {
                    if (closingCard == card && detail == null) ZoomBack(card, viewWas, retry: false);
                });
                return;
            }
            var face = element != null ? CardZoom.FindNamed(element, "CardFace") ?? element : null;
            // (Every card has an element: one scrolled out of view, or under the header, counts as not on screen.)
            if (CardZoom.WindowRect(face) is not { } onScreen || !InView(onScreen)) face = null;
            ZoomMorph.Rect? at = CardZoom.WindowRect(face) is { } rect ? CardZoom.Relative(rect, origin) : null;
            var offset = viewWas - origin;
            CardZoom.Flight? flight = null;
            if (at != null && face != null && card.ShowsPicture && card.HasThumbnail && CardZoom.FindNamed(face, "CardPicture") is { } picture)
            {
                flight = FlightOf(card, picture, CardZoom.WindowRect(picture), origin, offset);
            }
            // Not on screen (gone, or moved out of view): toward the middle, fading.
            zoom.Shrink(new CardZoom.Plan(at, at != null ? face : null, (face as Border)?.Padding.Top ?? 0, offset, flight));
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[app] card zoom failed: {ex.Message}");
            zoom.Finish();
        }
    }

    // A picture card's picture, flying between the card and the full view's
    // own picture (which must be laid out). origin: where the full view is laid
    // out in the window; offset: where it rests from there.
    private CardZoom.Flight? FlightOf(HistoryCard card, FrameworkElement? picture, ZoomMorph.Rect? pictureAt, Vector2 origin, Vector2 offset)
    {
        if (picture == null || pictureAt is not { } at || card.Thumbnail is not { } thumbnail
            || DetailImage.Visibility != Visibility.Visible || CardZoom.RectIn(DetailImage, DetailZoom) is not { } place)
        {
            return null;
        }
        // Inside the thumbnail's 1 px line.
        var inner = new ZoomMorph.Rect(at.X - origin.X + 1, at.Y - origin.Y + 1, Math.Max(1, at.W - 2), Math.Max(1, at.H - 2));
        double ratio = card.PixelWidth > 0 && card.PixelHeight > 0 ? (double)card.PixelWidth / card.PixelHeight : place.W / place.H;
        // The grid's card fits its picture whole into its box; the list's
        // crops it to its box, which is what the flying picture does too.
        var from = IsGrid ? ZoomMorph.Contain(inner, ratio) : inner;
        var to = place with { X = place.X + offset.X, Y = place.Y + offset.Y };
        return new CardZoom.Flight(from, to, thumbnail, ZoomMorph.CardRadius - 1, picture, DetailImage);
    }

    private void DetailTitle_ItemClicked(BreadcrumbBar sender, BreadcrumbBarItemClickedEventArgs args)
    {
        if (args.Index == 0) ShowList(animate: true);
    }

    // A file's bytes arriving, a device's new name, ... (Not its progress,
    // up to 4 times a second: the full view's bar is bound to that itself.)
    private void Detail_PropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (!HistoryCard.IsTransferProperty(e.PropertyName)) UpdateDetail();
    }

    private void UpdateDetail()
    {
        if (detail is not { } card) return;
        DetailOrigin.Text = PaneOrigin.Text = card.Origin;
        // A picture file's bytes have just arrived, or turned out not to be one.
        bool picture = card.ShowsPicture;
        if (card.IsFile && picture != (DetailImage.Visibility == Visibility.Visible)) ShowDetailContent(card);
        DetailCopy.Visibility = card.CanCopy ? Visibility.Visible : Visibility.Collapsed;
        DetailOpen.Visibility = DetailShowInFolder.Visibility = card.CanOpen ? Visibility.Visible : Visibility.Collapsed;
        DetailFacts.Text = picture ? card.ImageDetail
            : card.IsFile ? ""
            : card.IsText ? Format.Count(card.Item.TextLength, "character", "characters")
                + (card.Item.TextLength > MaxDetailChars ? $" - showing the first {MaxDetailChars:N0}. Copy copies all of it." : "")
            : "";
        DetailFacts.Visibility = DetailFacts.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private async Task LoadDetailImageAsync(HistoryCard card)
    {
        // The card's thumbnail at once, then the full-size decode.
        DetailImage.Source = card.Thumbnail;
        // Shrunk to fit, never enlarged past its own size.
        DetailImage.MaxWidth = card.PixelWidth > 0 ? card.PixelWidth : double.PositiveInfinity;
        var image = await host.LoadImageAsync(card.Key);
        if (detail == card && image != null) DetailImage.Source = image;
    }

    // A whole image fits in the view, under the buttons.
    private void DetailView_SizeChanged(object sender, SizeChangedEventArgs e) =>
        DetailImage.MaxHeight = Math.Max(160, e.NewSize.Height - 120);

    private void DetailCopy_Click(object sender, RoutedEventArgs e)
    {
        if (detail is { } card) Copy(card);
    }

    private async void DetailOpen_Click(object sender, RoutedEventArgs e)
    {
        if (detail is { } card) await OpenAsync(card, showInFolder: false);
    }

    private async void DetailShowInFolder_Click(object sender, RoutedEventArgs e)
    {
        if (detail is { } card) await OpenAsync(card, showInFolder: true);
    }

    private async void DetailDelete_Click(object sender, RoutedEventArgs e)
    {
        if (detail is { } card) await DeleteAsync(card);
    }

    // ---- dropping something in ---------------------------------------------------

    // Files, a picture or text dragged here from another app or a folder go to
    // your devices (DropSender).
    private static bool CanTake(DataPackageView data) => DropSender.CanTake(data);

    private void Page_DragOver(object sender, DragEventArgs e)
    {
        dropLeaveTimer?.Stop();
        if (draggingOut || !CanTake(e.DataView))
        {
            e.AcceptedOperation = DataPackageOperation.None;
            ShowDropHint(false);
            return;
        }
        e.AcceptedOperation = DataPackageOperation.Copy;
        e.DragUIOverride.Caption = "Send";
        ShowDropHint(true);
    }

    // Also raised moving from one element on the page to the next, just
    // before that one's DragEnter: the hint goes only if none follows.
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? dropLeaveTimer;

    private void Page_DragLeave(object sender, DragEventArgs e)
    {
        if (dropLeaveTimer == null)
        {
            dropLeaveTimer = DispatcherQueue.CreateTimer();
            dropLeaveTimer.Interval = TimeSpan.FromMilliseconds(80);
            dropLeaveTimer.IsRepeating = false;
            dropLeaveTimer.Tick += (_, _) => ShowDropHint(false);
        }
        dropLeaveTimer.Stop();
        dropLeaveTimer.Start();
    }

    private async void Page_Drop(object sender, DragEventArgs e)
    {
        dropLeaveTimer?.Stop();
        ShowDropHint(false);
        if (draggingOut || !CanTake(e.DataView)) return;
        var deferral = e.GetDeferral();
        try
        {
            await DropSender.SendAsync(host, e.DataView, App.MainAppWindow);
        }
        finally
        {
            deferral.Complete();
        }
    }

    // ---- the drop hint ----------------------------------------------------------

    // At once: the cards under acrylic, and the hint's text over it.
    private bool dropHintShown;

    private void ShowDropHint(bool show)
    {
        if (show == dropHintShown) return;
        dropHintShown = show;
        if (show)
        {
            DropHint.Visibility = Visibility.Visible;
            WatchDrag();
        }
        else
        {
            dropWatch?.Stop();
            DropHint.Visibility = Visibility.Collapsed;
        }
    }

    // A drag can leave without the page hearing of it (no DragLeave, and no
    // pointer events while another app drags): while the hint shows, it
    // goes as soon as no button is down or the pointer isn't over the page.
    // (Read as Windows' drag does: the buttons themselves, either one, and
    // the window under the pointer.)
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? dropWatch;

    [DllImport("user32.dll")]
    private static extern short GetAsyncKeyState(int key);
    private const int VK_LBUTTON = 0x01, VK_RBUTTON = 0x02;

    private static bool IsDown(int key) => (GetAsyncKeyState(key) & 0x8000) != 0;

    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out NativePoint point);
    [DllImport("user32.dll")]
    private static extern bool ScreenToClient(nint hwnd, ref NativePoint point);
    [DllImport("user32.dll")]
    private static extern nint WindowFromPoint(NativePoint point);
    [DllImport("user32.dll")]
    private static extern nint GetAncestor(nint hwnd, uint flags);
    private const uint GA_ROOT = 2;

    [StructLayout(LayoutKind.Sequential)]
    private struct NativePoint
    {
        public int X, Y;
    }

    private void WatchDrag()
    {
        if (dropWatch == null)
        {
            dropWatch = DispatcherQueue.CreateTimer();
            dropWatch.Interval = TimeSpan.FromMilliseconds(100);
            dropWatch.IsRepeating = true;
            dropWatch.Tick += (_, _) =>
            {
                if (!(IsDown(VK_LBUTTON) || IsDown(VK_RBUTTON)) || !PointerOverPage()) ShowDropHint(false);
            };
        }
        dropWatch.Start();
    }

    private bool PointerOverPage()
    {
        try
        {
            if (XamlRoot is not { } root || !GetCursorPos(out var at)) return false;
            nint hwnd = WinRT.Interop.WindowNative.GetWindowHandle(App.MainAppWindow);
            // Another window in front of this one there isn't over the page.
            if (GetAncestor(WindowFromPoint(at), GA_ROOT) != hwnd) return false;
            if (!ScreenToClient(hwnd, ref at)) return false;
            double scale = root.RasterizationScale;
            var page = PageRoot.TransformToVisual(null).TransformBounds(new Windows.Foundation.Rect(0, 0, PageRoot.ActualWidth, PageRoot.ActualHeight));
            return page.Contains(new Windows.Foundation.Point(at.X / scale, at.Y / scale));
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[app] couldn't tell where the pointer is: {ex.Message}");
            return false;
        }
    }

    // ---- the actions ------------------------------------------------------------

    private void Copy(HistoryCard card) => ItemActions.Copy(host, card, App.MainAppWindow);

    private Task DeleteAsync(HistoryCard card) => ItemActions.DeleteAsync(host, card, App.MainAppWindow);

    private async Task OpenAsync(HistoryCard card, bool showInFolder)
    {
        var window = App.MainAppWindow;
        string? path;
        try
        {
            // The first open copies the file out of ClipLink's store - maybe
            // a big one, so not on the UI thread.
            path = await Task.Run(() =>
            {
                string? copy = host.Engine.GetFileToOpen(card.Key);
                if (copy != null) FileOpener.MarkAsFromElsewhere(copy);
                return copy;
            });
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[app] couldn't prepare a file to open: {ex.Message}");
            window.ToastError("Couldn't open it", ex.Message);
            return;
        }
        if (path == null)
        {
            window.ToastError("Couldn't open it", "The file hasn't arrived on this PC.");
            return;
        }

        if (!showInFolder && FileOpener.IsProgram(path))
        {
            // Opening a program or script runs it - never without asking.
            var dialog = new ContentDialog
            {
                Title = $"Open {Path.GetFileName(path)}?",
                // (The source ends the clause, not the sentence: a short id ends in "…".)
                Content = MainWindow.Paragraph($"From {(card.Item.FromThisDevice ? "this PC" : card.Source)} - opening it runs it on this PC."),
                // Not the accent colour: opening isn't the suggested choice here.
                PrimaryButtonText = "Open",
                SecondaryButtonText = "Show in folder",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Close,
            };
            var choice = await window.ShowDialogAsync(dialog);
            if (choice == ContentDialogResult.None) return;
            showInFolder = choice == ContentDialogResult.Secondary;
        }

        try
        {
            if (showInFolder) FileOpener.ShowInFolder(path);
            else Process.Start(new ProcessStartInfo(path) { UseShellExecute = true });
        }
        catch (Exception ex) when (ex is Win32Exception or InvalidOperationException or IOException)
        {
            // e.g. no app is set up for this kind of file.
            Console.WriteLine($"[app] couldn't open {path}: {ex.Message}");
            window.ToastError("Couldn't open it", ex.Message);
        }
    }
}

// Picks a history card's content template by its kind.
public sealed class HistoryContentSelector : DataTemplateSelector
{
    public DataTemplate? TextTemplate { get; set; }
    public DataTemplate? ImageTemplate { get; set; }
    public DataTemplate? FileTemplate { get; set; }

    protected override DataTemplate? SelectTemplateCore(object item) => item switch
    {
        HistoryCard { IsPicture: true } => ImageTemplate,
        HistoryCard { IsFile: true } => FileTemplate,
        _ => TextTemplate,
    };

    protected override DataTemplate? SelectTemplateCore(object item, DependencyObject container) => SelectTemplateCore(item);
}
