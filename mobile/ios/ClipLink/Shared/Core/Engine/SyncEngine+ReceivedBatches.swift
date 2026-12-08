import Foundation

// Items copied together (docs/protocol.md "Items copied together") on their
// way to the clipboard: the engine's side of `ReceivedBatches`. A live entry
// with a `Batch` that is meant for the clipboard waits for the rest of its
// group; the group then goes to the app in ONE delivery, in `Index` order -
// unless something newer reached the clipboard while it waited, and then it
// is only stored. Entries without a `Batch` are delivered one by one, as
// ever. Everything here runs on the engine queue.
extension SyncEngine {

    /// A live member meant for the clipboard was received. The first of its
    /// group counts as one item meant for the clipboard (`lastApplySerial`);
    /// the others join it, so a file of the group waiting for its bytes is not
    /// beaten by its own siblings (see PendingFile.mayApply).
    func noteGroupMember(_ entry: ClipboardEntry) {
        if !receivedBatches.isCollecting(entry) { lastApplySerial += 1 }
        receivedBatches.accept(entry, generation: clipboardGeneration, serial: lastApplySerial, now: Date())
    }

    /// True when the entry belongs to a group being collected: it is held, and
    /// the whole group goes once it is complete.
    func collectGroupMember(_ entry: ClipboardEntry, fileURL: URL?) -> Bool {
        guard receivedBatches.isCollecting(entry) else { return false }
        if let group = receivedBatches.deliver(ReceivedMember(entry: entry, fileURL: fileURL), now: Date()) {
            applyCollected(group)
        }
        return true
    }

    /// A file of a group is still arriving: the group keeps waiting for it.
    func touchGroup(of entry: ClipboardEntry) {
        guard entry.batch != nil else { return }
        receivedBatches.touch(entry, now: Date())
    }

    /// Groups nothing reached for `ReceivedBatches.quietTime` go on with the
    /// members they have. On every engine tick.
    func collectQuietGroups(now: Date = Date()) {
        guard !receivedBatches.isEmpty else { return }
        for group in receivedBatches.takeQuiet(now: now) { applyCollected(group) }
    }

    /// A group is done. A file of it still on its way no longer goes on the
    /// clipboard by itself when it lands (it would replace the group). The rest
    /// goes to the app in one delivery, unless the user changed the clipboard
    /// or another item was meant for it since the group opened.
    func applyCollected(_ group: ReceivedBatches.Collected) {
        for entry in group.missing where entry.type == Wire.EntryType.file {
            guard let payload = FilePayload.parse(entry.content) else { continue }
            pendingFiles[FileStore.key(payload.fileHash)]?.apply = false
        }
        guard !group.members.isEmpty else { return }
        guard group.generation == clipboardGeneration, group.serial == lastApplySerial else {
            log("items copied together were only stored: something newer reached the clipboard")
            return
        }
        if group.members.count == 1, let only = group.members.first {
            handToApp(only.entry, fileURL: only.fileURL)
            return
        }
        if backgroundSession != nil { backgroundReceived.append(contentsOf: group.members.map(\.entry)) }
        let members = group.members
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.delegate?.syncEngine(self, didReceiveGroup: members)
        }
    }
}
