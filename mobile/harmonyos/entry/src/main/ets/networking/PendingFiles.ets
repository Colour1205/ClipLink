// When a file entry that waited for its bytes may still go on the clipboard
// (design/sync-dedupe-spec.md 6.4). Plain code, so entry/src/test can run it;
// SyncManager keeps the waiting entries.

// Whether a file whose entry was set to go on the clipboard when the
// pasteboard's change count was `armedGeneration` still may now that its
// bytes are here (count `generation`): only if nothing newer reached the
// clipboard while it was arriving - the user copied nothing, and ClipLink put
// nothing newer there. However long a big file took (a 4 GB file can take
// longer than any fixed limit), it then still goes there, as Windows'
// ClipboardMark does. A count that can't be read (-1) never matches one that
// could.
export function pendingFileMayApply(armedGeneration: number, generation: number): boolean {
  return generation === armedGeneration;
}
