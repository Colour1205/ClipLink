using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Automation.Provider;
using Microsoft.UI.Xaml.Controls;
using Windows.Foundation;

namespace ClipLink;

// A row or a tile of the tray flyout: takes keyboard focus, lights up under
// the pointer (its HoverFill, and HoverOnly - the delete button - shows),
// and is a list item a screen reader can invoke (Invoked: copy it).
public sealed partial class FlyoutItem : ContentControl
{
    public FlyoutItem()
    {
        IsTabStop = true;
        UseSystemFocusVisuals = true;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        VerticalContentAlignment = VerticalAlignment.Stretch;
        PointerEntered += (_, _) => SetHot(pointer: true);
        PointerExited += (_, _) => SetHot(pointer: false);
        PointerCanceled += (_, _) => SetHot(pointer: false);
        // Focus from the keyboard shows the delete button too (a click's
        // doesn't: it goes with the pointer; nor does the flyout's own on
        // opening, which a click on the tray icon may have done).
        GotFocus += (_, _) => SetHot(focus: FocusState == FocusState.Keyboard);
        LostFocus += (_, _) => SetHot(focus: false);
    }

    // The item it shows (its Tag, set by the template).
    public HistoryCard? Card => Tag as HistoryCard ?? DataContext as HistoryCard;

    public event TypedEventHandler<FlyoutItem, object?>? Invoked;

    private bool pointerOver, focused;

    private void SetHot(bool? pointer = null, bool? focus = null)
    {
        pointerOver = pointer ?? pointerOver;
        focused = focus ?? focused;
        Show("HoverFill", pointerOver);
        Show("HoverOnly", pointerOver || focused);
    }

    private void Show(string part, bool shown)
    {
        if (FindName(part) is UIElement element) element.Opacity = shown ? 1 : 0;
    }

    // Recycled for another item: not lit any more.
    public void Reset()
    {
        pointerOver = focused = false;
        SetHot();
    }

    protected override AutomationPeer OnCreateAutomationPeer() => new Peer(this);

    private sealed partial class Peer(FlyoutItem owner) : FrameworkElementAutomationPeer(owner), IInvokeProvider
    {
        protected override AutomationControlType GetAutomationControlTypeCore() => AutomationControlType.ListItem;

        protected override string GetClassNameCore() => nameof(FlyoutItem);

        protected override object GetPatternCore(PatternInterface patternInterface) =>
            patternInterface == PatternInterface.Invoke ? this : base.GetPatternCore(patternInterface);

        public void Invoke() => owner.Invoked?.Invoke(owner, null);
    }
}
