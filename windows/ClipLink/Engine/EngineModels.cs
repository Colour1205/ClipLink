using ClipboardDaemon.Storage;

namespace ClipboardDaemon.Engine;

// What ClipLinkEngine hands the UI - plain immutable snapshots, safe to keep
// and to pass between threads.

public enum EngineState
{
    NotStarted,
    // Listening for peers, discovery and the clipboard watcher running.
    Running,
    // Start() couldn't listen on its TCP port (Error says why) - nothing is
    // running, but the stores (history, device name, passcode...) can still
    // be read and changed. Retry() tries again; Stop() ends it for good.
    Faulted,
    // Stop() was called. Final: a new ClipLinkEngine is needed to run again.
    Stopped,
}

// Error is a user-presentable sentence: why the engine is Faulted, or while
// Running, something that isn't working (e.g. LAN discovery couldn't start
// - peers can still be reached by address). Null when all is well.
public sealed record EngineStatus(EngineState State, string? Error);

public sealed record EngineOptions
{
    // UDP port for LAN discovery beacons. Every device on the network uses
    // the same one, so only tests change it.
    public int DiscoveryPort { get; init; } = 49000;

    // False for tests and tools only: the system clipboard is never read or
    // written (copies to the clipboard stay queued, never applied).
    public bool WatchClipboard { get; init; } = true;

    // True for tests and tools only: accept connections on 127.0.0.1 only
    // and run no LAN discovery - nothing is reachable from the network (and
    // no Windows Firewall prompt).
    public bool LoopbackOnly { get; init; } = false;

    // For tests and tools only: the sync protocol this engine sends in its
    // handshake and speaks (see HandshakeMessage.Protocol). 1 stands in for a
    // build from before protocol 2.
    public int Protocol { get; init; } = Networking.HandshakeMessage.CurrentProtocol;

    // For tests and tools only: what this engine says in its handshake it can
    // do (see HandshakeMessage.Caps). Empty stands in for a build from before
    // them: no file_ack sent, no stream paced.
    public IReadOnlyList<string> Caps { get; init; } = Networking.HandshakeMessage.CurrentCaps;

    // For tests and tools only: how long a paced file stream waits for an ack
    // before it is given up on (see SendWindow.AckTimeout).
    public TimeSpan FileAckTimeout { get; init; } = Networking.SendWindow.AckTimeout;

    // For tests and tools only: how long a paced stream coming in may go
    // with nothing new before it is given up on and asked for again (see
    // SendWindow.StallTimeout).
    public TimeSpan FileStallTimeout { get; init; } = Networking.SendWindow.StallTimeout;

    // For tests and tools only: how long a received batch waits with no new
    // member before the ones here go on the clipboard (see ReceivedBatches).
    public TimeSpan BatchQuiet { get; init; } = TimeSpan.FromSeconds(10);

    // The BLE central the fallback dials with (the app's WinBleCentral; a
    // fake in tests). Null: this PC never dials over BLE.
    public Ble.IBleCentral? BleCentral { get; init; }

    // The BLE peripheral phones dial (the app's WinGattServer; a fake in
    // tests). Null: this PC never advertises.
    public Ble.IBlePeripheral? BlePeripheral { get; init; }

    // The BLE keys (see IBleKeys). Null: none, so no device is ever a BLE
    // candidate.
    public Ble.IBleKeys? BleKeys { get; init; }

    // The user's Bluetooth switch as the engine starts (SetBluetooth changes
    // it while running).
    public bool Bluetooth { get; init; } = true;

    // For tests only: how long a device goes without a link before it is a
    // BLE candidate (see BleFallbackClock.Wait).
    public TimeSpan BleFallbackWait { get; init; } = Ble.BleFallbackClock.Wait;

    // For tests only: how long a head's link must stay open for a promoted
    // standby to send a delta from it (see HeadMarks.HeadSettleMs).
    public TimeSpan HeadSettle { get; init; } = TimeSpan.FromMilliseconds(Storage.HeadMarks.HeadSettleMs);
}

// A device's pairing payload - what the QR code and "copy pairing info" carry,
// and what TrustPairingPayload / PairByAddressAsync accept: its public key
// plus its optional off-LAN (Tailscale) address, bundled so pairing captures
// both in one exchange. Name (the device's display name) is optional -
// absent from older builds' payloads.
public record PairingInfo(string PublicKey, string? Address = null, string? Name = null);

// One row of GetDevices(): every trusted device plus every untrusted one
// currently beaconing, already in display order - trusted first, then by
// name case-insensitively (unnamed ones last, by id), then by id. Never by
// connection state or last-seen time, so rows don't move on their own. Name
// is null until the device has told us one; Addresses is every address it's
// known at, deduplicated: the LAN address its last beacon came from, then its
// off-LAN (Tailscale) one - the one its beacon advertises and/or the one
// stored with its trust (which the latest connection back-fills).
// Blocked: this PC refuses to hear from it - it is listed last,
// and even when silent, so it can be unblocked. ConnectedAddress: the address
// the live connection runs over, only while there is one - the one address a
// device card shows (Addresses is the full list, for the detail view).
// OverBluetooth: the live connection is the BLE fallback (ConnectedAddress is
// then null; the card shows a Bluetooth icon).
public record DeviceListing(string PublicKey, string? Name, bool Trusted, bool Connected, IReadOnlyList<string> Addresses, bool Blocked = false, string? ConnectedAddress = null, bool Waiting = false, bool OverBluetooth = false);

// A pairing request waiting for Accept/Reject: the peer's (signature-
// verified) device id, the display name its handshake or beacon carried
// (null if unknown - show DeviceLabel.Of) and the address it connected from
// or was dialled at.
public sealed record PendingPairing(string DeviceId, string? Name, string? Address);

// How a pending pairing request ended.
public enum PairingDecision
{
    Accepted,
    Rejected,
    // Nobody decided: the request expired unanswered, or the engine stopped.
    Abandoned,
}

// What PairByAddressAsync achieved.
public enum PairOutcome
{
    // An already-trusted device: connected (and syncing) straight away.
    Connected,
    // A new device with the same passcode: trusted and connected.
    PairedByPasscode,
    // A new device: a pairing request is now pending here (PairingRequested
    // fired) - Accept it here, and on the other device too.
    Pending,
    // Another pairing request is already pending here - decide that one first.
    Busy,
    // Reached the device but it refused: it didn't take this PC (it blocked
    // it, or it is an older build whose pairing screen is closed and has no
    // matching passcode).
    Refused,
    // Nothing answered at that address (or it didn't finish the handshake).
    Unreachable,
    // Not an address, or a pairing payload without one.
    InvalidAddress,
    // The address is this PC's own.
    ThisDevice,
    // The device is blocked here - unblock it first.
    Blocked,
    // The engine isn't running.
    NotRunning,
}

// What ShareFilesAsync did: Shared - the paths now in history and on their
// way to the other devices, in the order given; Skipped - the rest, each with
// why (Error: the system's message, for a file that couldn't be read or
// stored).
public sealed record ShareResult(IReadOnlyList<string> Shared, IReadOnlyList<SkippedShare> Skipped);

public sealed record SkippedShare(string Path, FileSkipReason Reason, string? Error);

// One synced-history row for the UI, in display order from GetHistory(): what
// just arrived on top - a live item alone, a sync from a device as a block with
// its newest new item (the one put on the clipboard) first - newest block
// first, then everything else newest first by time. In memory only: after a
// restart it is all newest first by time. Light on purpose: never the full text, the image or the file bytes - fetch those
// by Key (GetText, GetImageBytes, GetFileToOpen) only when needed. Key is
// stable for the entry's lifetime (ClipboardEntry.Key(): its signature), so
// it also works as a cache key for thumbnails.
//   Type          "text", "image" or "file" (anything else: an unknown kind)
//   DeviceName    the source device's name, null if unknown (DeviceLabel.Of);
//                 this device's own name when FromThisDevice
//   TimestampUtc  when it was copied, in UTC
//   TextPreview   text only: the first PreviewLength characters
//   TextLength    text only: the full length in characters
//   FileName      file only, exactly as the sender named it (untrusted text)
//   SizeBytes     file: its size; image: the image's size; text: null
//   IsAvailable   file: its bytes are stored here (Copy/Open work); false
//                 while they're still arriving or were never received.
//                 Always true for text and images.
//   BatchId       set when this entry came in a peer's sync (a history_batch, or
//                 the answers to a history_request) that added two or more new
//                 entries (HistoryBatch.GroupMinItems): entries with the same
//                 BatchId arrived together, are listed together (the front card
//                 first), and the UI may show them as one stack. Null otherwise.
//                 In memory only: nothing is saved or sent, so it is null again
//                 after a restart.
//   BatchExpected while that sync's history_head promised more entries than
//                 have arrived (the rest is still on its way): how many in
//                 all, so the stack can show its size at once. Null otherwise.
//   Quiet         arrived in a version 2 sync after its first item: shown, but
//                 not announced with a notification (only the first is).
//   FileHash      file only: its SHA-256, as GetTransfers names the file
//                 while its bytes arrive. Null for anything else.
public sealed record HistoryItem(
    string Key,
    string Type,
    string DeviceId,
    string? DeviceName,
    bool FromThisDevice,
    DateTime TimestampUtc,
    string? TextPreview,
    int TextLength,
    string? FileName,
    long? SizeBytes,
    bool IsAvailable,
    string? BatchId = null,
    int? BatchExpected = null,
    bool Quiet = false,
    string? FileHash = null)
{
    public const int PreviewLength = 1000;
}

// Where a file whose bytes this PC is waiting for stands (see GetTransfers).
public enum TransferPhase
{
    // Its bytes are arriving: Received of Total (null if its entry didn't say).
    Receiving,
    // Just stored: the bar can fill and go.
    Done,
    // A transfer of it broke off or failed its check, and it has been asked
    // for again.
    Retrying,
    // It was asked for as often as it is asked, or there was no device to
    // ask: it waits for one that has it to connect.
    NoSender,
}

// One file in GetTransfers. Received and Total only mean something while
// Receiving.
public sealed record IncomingTransfer(string FileHash, TransferPhase Phase, long Received = 0, long? Total = null);
