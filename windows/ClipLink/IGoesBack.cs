namespace ClipLink;

// A page that can show a view of its own over its main one (Settings > Auto
// connect, Devices > a device or Add a device). The system back - Alt+Left,
// the mouse's back button, a keyboard's Back key - is sent to the page that
// is showing (MainWindow), which goes back one step: true if it did, false
// when it was already on its main view.
internal interface IGoesBack
{
    bool GoBack();
}
