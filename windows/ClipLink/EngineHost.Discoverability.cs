using ClipboardDaemon.Engine;

namespace ClipLink;

// Discoverability as the pages see it: Settings and the pairing view both pick
// it, and each follows a change made on the other (PropertyChanged).
public sealed partial class EngineHost
{
    public Discoverability Discoverability => Engine.Status.State == EngineState.NotStarted
        ? Discoverability.On : Engine.Discoverability;

    public void SetDiscoverability(Discoverability mode)
    {
        if (mode == Discoverability) return;
        Engine.SetDiscoverability(mode);
        Raise(nameof(Discoverability));
    }

    // The pairing view is on screen, or not any more (DevicesPage).
    public void SetPairingScreenOpen(bool open)
    {
        if (Engine.Status.State == EngineState.NotStarted) return;
        Engine.SetPairingScreenOpen(open);
    }
}
