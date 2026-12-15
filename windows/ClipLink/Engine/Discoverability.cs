namespace ClipboardDaemon.Engine;

// Who can find this PC and ask it to pair. The setting changes what strangers
// get; devices already paired reconnect in every mode.
public enum Discoverability
{
    Off,
    // Only while the pairing view is on screen.
    WhenPairing,
    On,
}

// The one rule every gate reads (beacon sending, beacon replies, the handshake
// and the pairing request), apart from the engine so it can be tested without
// one. The same rule is in every platform's engine: change them together.
//
// Hidden (Off, or When pairing with the pairing view closed) means: no
// broadcast beacon, beacons answered and sent only to trusted devices, and a
// stranger's handshake refused before its signature is checked. What the user
// starts from here (pair by address, a pasted code) is never gated, nor is a
// shared passcode: knowing it isn't spam.
public static class DiscoverabilityRule
{
    public static bool VisibleToStrangers(Discoverability mode, bool pairingScreenOpen) => mode switch
    {
        Discoverability.On => true,
        Discoverability.WhenPairing => pairingScreenOpen,
        _ => false,
    };

    // Whether a beacon from this device gets this PC's beacon back. Visible:
    // anyone's, as before the setting existed. Hidden: a trusted device's
    // only, so it learns where this PC is and can dial it.
    public static bool ShouldAnswer(bool visible, bool trusted, bool blocked) =>
        visible || (trusted && !blocked);
}
