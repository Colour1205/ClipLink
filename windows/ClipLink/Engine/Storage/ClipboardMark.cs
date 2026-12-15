namespace ClipboardDaemon.Storage;

// Where the clipboard stood at one moment, to tell later whether anything
// newer went on it since (see ClipboardSync.ChangedSince): its sequence
// number, and how many writes ClipLink had queued for it. A write ClipLink
// queues after the mark is newer, even while it is still on its way; one it
// queued before and only lands after is not.
public readonly record struct ClipboardMark(uint Sequence, long Queued);
