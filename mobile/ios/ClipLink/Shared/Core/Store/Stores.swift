import Darwin
import Foundation

// Local persistence. Each store is a small JSON file (or a directory of
// blobs) under one root, written atomically. None of these types lock:
// SyncEngine touches them only from its own serial queue.

// MARK: - Atomic JSON file

struct JSONFile {
    let url: URL

    func read() -> Any? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    /// Modification date and size, to notice another process's writes (the
    /// size as well, in case two writes land within the date's resolution).
    func stamp() -> FileStamp? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date else { return nil }
        return FileStamp(modified: modified, size: (attributes[.size] as? NSNumber)?.int64Value ?? -1)
    }

    func write(_ object: Any) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic])
    }
}

/// What a store last saw of its file (see JSONFile.stamp).
struct FileStamp: Equatable {
    let modified: Date
    let size: Int64
}

// MARK: - Cross-process lock

/// The app and its Share extension are separate processes over the same
/// files. Every store mutation takes this exclusive advisory lock and first
/// re-reads the file if the other process changed it, so neither overwrites
/// the other's additions with a stale copy. Held only for the duration of one
/// mutation (never across a suspension point).
final class StoreLock {
    private static var locks: [String: StoreLock] = [:]
    private static let registry = NSLock()
    private let fd: Int32
    private let local = NSLock()

    static func shared(for directory: URL) -> StoreLock {
        registry.lock()
        defer { registry.unlock() }
        let path = directory.appendingPathComponent(".store.lock").path
        if let existing = locks[path] { return existing }
        let lock = StoreLock(path: path)
        locks[path] = lock
        return lock
    }

    private init(path: String) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        fd = open(path, O_CREAT | O_RDWR, 0o600)
    }

    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        local.lock()
        if fd >= 0 { _ = flock(fd, LOCK_EX) }
        defer {
            if fd >= 0 { _ = flock(fd, LOCK_UN) }
            local.unlock()
        }
        return try body()
    }
}

// MARK: - Trust store

/// A device this one has agreed to sync with, plus the last address it was
/// reachable at (for reconnecting without a beacon - off-LAN, or on iOS where
/// broadcast beacons may not be receivable at all) and the latest name it
/// gave itself.
public struct TrustedDevice: Equatable {
    public var publicKey: String
    public var address: String?
    public var name: String?

    public init(publicKey: String, address: String? = nil, name: String? = nil) {
        self.publicKey = publicKey
        self.address = address
        self.name = name
    }
}

/// Mirrors TrustStore.cs / TrustStore.kt / TrustStore.ets, including the
/// deliberate parity gap: public keys and addresses are not encrypted at rest
/// (they are not secrets), but the file sits inside iOS data protection.
public final class TrustStore {
    private let file: JSONFile
    private let lock: StoreLock
    private var devices: [TrustedDevice]
    private var stamp: FileStamp?

    public init(directory: URL) {
        file = JSONFile(url: directory.appendingPathComponent("trusted_devices.json"))
        lock = StoreLock.shared(for: directory)
        devices = Self.load(file)
        stamp = file.stamp()
    }

    /// Re-reads the file if it changed since this process last looked: the
    /// Share extension (a separate process) may have written it. Every return
    /// to the foreground asks, and mostly nothing changed.
    public func reload() {
        lock.withLock {
            guard file.stamp() != stamp else { return }
            devices = Self.load(file)
            stamp = file.stamp()
        }
    }

    /// Lock, catch up with the other process, mutate, save.
    private func mutate(_ body: () -> Bool) {
        lock.withLock {
            if file.stamp() != stamp { devices = Self.load(file) }
            if body() { save() }
            stamp = file.stamp()
        }
    }

    private static func load(_ file: JSONFile) -> [TrustedDevice] {
        let raw = file.read() as? [[String: Any]] ?? [] // corrupt -> start empty, like every other port
        return raw.compactMap { obj in
            guard let key = obj["publicKey"] as? String, !key.isEmpty else { return nil }
            let address = (obj["address"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            // Earlier builds stored peers' names exactly as they came.
            let name = DeviceName.sanitize(obj["name"] as? String)
            return TrustedDevice(publicKey: key, address: address, name: name)
        }
    }

    public var all: [TrustedDevice] { devices }

    public func isTrusted(_ publicKey: String) -> Bool {
        devices.contains { $0.publicKey == publicKey }
    }

    public func device(_ publicKey: String) -> TrustedDevice? {
        devices.first { $0.publicKey == publicKey }
    }

    /// Upsert. A nil address never erases a cached one - back-filling an
    /// address later is what makes reconnect-without-beacon work. A nil name
    /// likewise never erases a known one.
    public func trust(_ publicKey: String, address: String? = nil, name: String? = nil) {
        let address = address.flatMap { $0.isEmpty ? nil : $0 }
        let name = name.flatMap { $0.isEmpty ? nil : $0 }
        mutate {
            if let index = devices.firstIndex(where: { $0.publicKey == publicKey }) {
                var changed = false
                if let address, devices[index].address != address {
                    devices[index].address = address
                    changed = true
                }
                if let name, devices[index].name != name {
                    devices[index].name = name
                    changed = true
                }
                return changed
            } else {
                devices.append(TrustedDevice(publicKey: publicKey, address: address, name: name))
            }
            return true
        }
    }

    /// Records the latest name a TRUSTED device gave itself in a handshake,
    /// once that connection has decrypted a line (the handshake signature
    /// doesn't cover the name) - never a beacon's, which is unauthenticated
    /// UDP. Never adds trust, never touches the address, and an unknown
    /// (nil/empty) name never erases a known one.
    public func updateName(_ publicKey: String, name: String?) {
        guard let name = name.flatMap({ $0.isEmpty ? nil : $0 }) else { return }
        // Every connection calls this: skip the lock and file check when
        // nothing changed.
        guard let current = device(publicKey), current.name != name else { return }
        mutate {
            guard let index = devices.firstIndex(where: { $0.publicKey == publicKey }), devices[index].name != name else { return false }
            devices[index].name = name
            return true
        }
    }

    /// Forgets the cached address but keeps the trust - for when an address
    /// turned out to answer as a different identity (Program.cs's
    /// "clearing that stale address" case).
    public func clearAddress(_ publicKey: String) {
        mutate {
            guard let index = devices.firstIndex(where: { $0.publicKey == publicKey }), devices[index].address != nil else { return false }
            devices[index].address = nil
            return true
        }
    }

    public func untrust(_ publicKey: String) {
        mutate {
            devices.removeAll { $0.publicKey == publicKey }
            return true
        }
    }

    private func save() {
        file.write(devices.map { device -> [String: Any] in
            var obj: [String: Any] = ["publicKey": device.publicKey]
            if let address = device.address { obj["address"] = address }
            if let name = device.name { obj["name"] = name }
            return obj
        })
    }
}

// MARK: - Block list

/// A device the user blocked: its pairing requests never come through, it is
/// never auto-trusted (not even by a matching passcode) and never dialled.
/// Local only - nothing about a block goes on the wire.
public struct BlockedDevice: Equatable {
    public var publicKey: String
    /// The name it last gave itself, kept only so its card can still be
    /// titled when the device isn't around to say.
    public var name: String?
    public var blockedAt: Date

    public init(publicKey: String, name: String? = nil, blockedAt: Date = Date()) {
        self.publicKey = publicKey
        self.name = name
        self.blockedAt = blockedAt
    }
}

/// Shared with the Share extension like the trust store, so a block applies
/// there too (the extension refuses every untrusted peer anyway).
public final class BlockStore {
    private let file: JSONFile
    private let lock: StoreLock
    private var devices: [BlockedDevice]
    private var stamp: FileStamp?

    public init(directory: URL) {
        file = JSONFile(url: directory.appendingPathComponent("blocked_devices.json"))
        lock = StoreLock.shared(for: directory)
        devices = Self.load(file)
        stamp = file.stamp()
    }

    /// See TrustStore.reload.
    public func reload() {
        lock.withLock {
            guard file.stamp() != stamp else { return }
            devices = Self.load(file)
            stamp = file.stamp()
        }
    }

    private func mutate(_ body: () -> Bool) {
        lock.withLock {
            if file.stamp() != stamp { devices = Self.load(file) }
            if body() { save() }
            stamp = file.stamp()
        }
    }

    private static func load(_ file: JSONFile) -> [BlockedDevice] {
        let raw = file.read() as? [[String: Any]] ?? []
        return raw.compactMap { obj in
            guard let key = obj["publicKey"] as? String, !key.isEmpty else { return nil }
            let at = (obj["blockedAt"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? Date(timeIntervalSince1970: 0)
            return BlockedDevice(publicKey: key, name: DeviceName.sanitize(obj["name"] as? String), blockedAt: at)
        }
    }

    public var all: [BlockedDevice] { devices }

    public func isBlocked(_ publicKey: String) -> Bool {
        devices.contains { $0.publicKey == publicKey }
    }

    public func device(_ publicKey: String) -> BlockedDevice? {
        devices.first { $0.publicKey == publicKey }
    }

    /// Idempotent. A known name is kept when the new one is nil.
    public func block(_ publicKey: String, name: String? = nil) {
        let name = name.flatMap { $0.isEmpty ? nil : $0 }
        mutate {
            if let index = devices.firstIndex(where: { $0.publicKey == publicKey }) {
                guard let name, devices[index].name != name else { return false }
                devices[index].name = name
                return true
            }
            devices.append(BlockedDevice(publicKey: publicKey, name: name))
            return true
        }
    }

    public func unblock(_ publicKey: String) {
        mutate {
            let before = devices.count
            devices.removeAll { $0.publicKey == publicKey }
            return devices.count != before
        }
    }

    private func save() {
        file.write(devices.map { device -> [String: Any] in
            var obj: [String: Any] = ["publicKey": device.publicKey, "blockedAt": device.blockedAt.timeIntervalSince1970]
            if let name = device.name { obj["name"] = name }
            return obj
        })
    }
}

// MARK: - File store

/// Content-addressed blobs keyed by LOWERCASE SHA-256 hex. Windows spells
/// hashes in uppercase; storing by the lowercased form keeps one copy per
/// content on iOS's case-sensitive filesystem regardless of who named it.
public final class FileStore {
    public let root: URL
    private let blobs: URL
    private let incoming: URL
    /// Human-named copies handed to share sheets / Quick Look / the Files app.
    public let exports: URL
    /// The base64 text of big pictures, which HistoryStore keeps out of
    /// history.json, named by the SHA-256 of that text (see HistoryStore.inlineLimit).
    private let inline: URL

    public init(directory: URL) {
        root = directory.appendingPathComponent("files", isDirectory: true)
        blobs = root.appendingPathComponent("blobs", isDirectory: true)
        incoming = root.appendingPathComponent("incoming", isDirectory: true)
        exports = root.appendingPathComponent("exports", isDirectory: true)
        inline = root.appendingPathComponent("inline", isDirectory: true)
        for dir in [blobs, incoming, exports, inline] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        // Anything half-received when the app last died is unrecoverable
        // (the chunk stream it belonged to is gone). Only STALE parts go:
        // this store is shared with the Share extension, which must not wipe
        // a download the app still has in flight.
        clearIncoming(olderThan: 30 * 60)
    }

    /// Lowercased and reduced to hex digits, so no peer-supplied string can
    /// ever become a path component with "/" or ".." in it (parsers already
    /// reject non-SHA-256 hashes; this is defence in depth).
    public static func key(_ hash: String) -> String {
        let hex = hash.lowercased().filter { $0.isHexDigit && $0.isASCII }
        return hex.isEmpty ? "invalid" : hex
    }

    public func url(for hash: String) -> URL {
        blobs.appendingPathComponent(Self.key(hash))
    }

    public func incomingURL(for hash: String) -> URL {
        incoming.appendingPathComponent(Self.key(hash) + ".part")
    }

    public func exists(_ hash: String) -> Bool {
        FileManager.default.fileExists(atPath: url(for: hash).path)
    }

    public func size(_ hash: String) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url(for: hash).path)[.size] as? NSNumber)?.int64Value
    }

    public func write(_ data: Data, hash: String) throws {
        try data.write(to: url(for: hash), options: [.atomic])
    }

    /// Free space for what the user wants kept (iOS counts what it would
    /// purge for it); nil when it can't be told.
    public func availableCapacity() -> Int64? {
        (try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }

    /// Moves (or copies, when moving isn't possible) an existing file in.
    public func adopt(_ source: URL, hash: String, move: Bool) throws {
        let destination = url(for: hash)
        if FileManager.default.fileExists(atPath: destination.path) { return }
        if move {
            try FileManager.default.moveItem(at: source, to: destination)
        } else {
            try FileManager.default.copyItem(at: source, to: destination)
        }
    }

    public func delete(_ hash: String) {
        try? FileManager.default.removeItem(at: url(for: hash))
    }

    public func clearIncoming(olderThan age: TimeInterval = 0) {
        let items = (try? FileManager.default.contentsOfDirectory(at: incoming, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let cutoff = Date().addingTimeInterval(-age)
        for item in items {
            let modified = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if age == 0 || modified < cutoff { try? FileManager.default.removeItem(at: item) }
        }
    }

    /// A copy named for humans (a blob's own name is its hash), for share
    /// sheets and Quick Look. Reuses an existing export of the same size.
    public func exportCopy(hash: String, fileName: String) throws -> URL {
        let folder = exports.appendingPathComponent(Self.key(hash), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(Self.sanitize(fileName))
        let source = url(for: hash)
        let fm = FileManager.default
        if fm.fileExists(atPath: target.path),
           let a = try? fm.attributesOfItem(atPath: target.path)[.size] as? NSNumber,
           let b = try? fm.attributesOfItem(atPath: source.path)[.size] as? NSNumber,
           a == b {
            return target
        }
        try? fm.removeItem(at: target)
        try fm.copyItem(at: source, to: target)
        return target
    }

    public func clearExports() {
        try? FileManager.default.removeItem(at: exports)
        try? FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
    }

    /// Drops one blob's human-named copies (see exportCopy).
    public func removeExport(_ hash: String) {
        try? FileManager.default.removeItem(at: exports.appendingPathComponent(Self.key(hash), isDirectory: true))
    }

    /// Drops the human-named copies of every blob not in `keys` (lowercase).
    public func removeExports(keeping keys: Set<String>) {
        let folders = (try? FileManager.default.contentsOfDirectory(at: exports, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where !keys.contains(folder.lastPathComponent) {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    // MARK: Pictures kept out of history.json

    public func inlineURL(for hash: String) -> URL {
        inline.appendingPathComponent(Self.key(hash))
    }

    func hasInline(_ hash: String) -> Bool {
        FileManager.default.fileExists(atPath: inlineURL(for: hash).path)
    }

    func writeInline(_ text: String, hash: String) throws {
        try Data(text.utf8).write(to: inlineURL(for: hash), options: [.atomic])
    }

    /// The base64 text, exactly as the entry carried it. Nil when the file is
    /// gone or unreadable.
    func readInline(_ hash: String) -> String? {
        guard let data = try? Data(contentsOf: inlineURL(for: hash), options: .mappedIfSafe) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func deleteInline(_ hash: String) {
        try? FileManager.default.removeItem(at: inlineURL(for: hash))
    }

    /// Drops every picture file not in `keys` (lowercase) - left by a process
    /// that died between writing it and writing history.json - once it is
    /// older than `age`: the other process may have just written one and be
    /// about to save the history that names it.
    func removeInline(keeping keys: Set<String>, olderThan age: TimeInterval) {
        let items = (try? FileManager.default.contentsOfDirectory(at: inline, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let cutoff = Date().addingTimeInterval(-age)
        for item in items where !keys.contains(item.lastPathComponent) {
            let modified = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if modified < cutoff { try? FileManager.default.removeItem(at: item) }
        }
    }

    /// At most this many UTF-16 units (a .NET or Java string's length)...
    static let maxNameLength = 120
    /// ... and this many bytes of UTF-8: APFS caps a name at 255 bytes, not
    /// characters (120 CJK characters are 360), and a receiver may still add
    /// " (1)" to it. The same limits as Android's and HarmonyOS' FileNames.
    static let maxNameBytes = 240
    /// Longer, and an extension is dropped rather than kept whole.
    static let maxExtensionLength = 20

    /// Characters Windows refuses in a name. (Its separators never get this
    /// far: only the last path segment is kept.)
    private static let invalidNameCharacters = CharacterSet(charactersIn: "\\/:*?\"<>|")

    /// A name from somewhere else - a peer's FilePayload, or what a shared
    /// or picked file calls itself - made safe to create inside a folder, by
    /// the same rule as FileNames.cs and Android's and HarmonyOS' FileNames,
    /// so a name comes out the same on every device: only its last path
    /// segment counts (a "../../x" or "C:\...\Startup\x.exe" lands in the
    /// folder it is put in); control characters and the invisible bidi and
    /// zero-width ones are removed, the set a device name loses
    /// (DeviceName.isHidden: a right-to-left override disguises
    /// "invoice\u{202E}txt.exe"), and characters a peer's file system
    /// rejects become "_"; trimmed, then no trailing dots or spaces (so "."
    /// and ".." are nothing) - leading dots stay; capped as above by code
    /// point, never half of one, keeping an extension of up to 20. Never
    /// empty: "file".
    public static func sanitize(_ name: String) -> String {
        let scalars = Array(name.unicodeScalars)
        let start = scalars.lastIndex(where: { $0 == "/" || $0 == "\\" }).map { $0 + 1 } ?? 0
        var kept = String.UnicodeScalarView()
        for scalar in scalars[start...] where !DeviceName.isHidden(scalar) {
            kept.append(invalidNameCharacters.contains(scalar) ? "_" : scalar)
        }
        var cleaned = trimmingTrailingDotsAndSpaces(String(kept).trimmingCharacters(in: .whitespacesAndNewlines))
        if cleaned.isEmpty { return "file" }
        if cleaned.utf16.count > maxNameLength || cleaned.utf8.count > maxNameBytes {
            // From the last dot on, as Path.GetExtension has it.
            var ext = cleaned.unicodeScalars.lastIndex(of: ".").map { String(cleaned.unicodeScalars[$0...]) } ?? ""
            if ext.utf16.count > maxExtensionLength { ext = "" }
            // Whole code points only, as the other platforms count them: the
            // stem ends before the first one that would go over either limit.
            var stem = String.UnicodeScalarView()
            var length = ext.utf16.count
            var bytes = ext.utf8.count
            for scalar in cleaned.unicodeScalars {
                length += UTF16.width(scalar)
                bytes += UTF8.width(scalar)
                guard length <= maxNameLength, bytes <= maxNameBytes else { break }
                stem.append(scalar)
            }
            cleaned = trimmingTrailingDotsAndSpaces(String(stem)) + ext
            // A stem of nothing but dots and spaces trims away entirely - and
            // with no extension left either, "" would name the folder itself.
            if cleaned.isEmpty { return "file" }
        }
        return cleaned
    }

    /// Windows drops a name's trailing dots and spaces itself.
    private static func trimmingTrailingDotsAndSpaces(_ text: String) -> String {
        var scalars = text.unicodeScalars
        while let last = scalars.last, last == "." || last == " " { scalars.removeLast() }
        return String(scalars)
    }
}

// MARK: - History store

/// A picture HistoryStore keeps out of history.json (see `inlineLimit`): the
/// SHA-256 of its base64 text, which names its file in FileStore, that text's
/// length, and the picture's content print, so it never has to be read back
/// and decoded just to be compared.
struct InlineRef: Equatable {
    let hash: String
    let length: Int
    let print: String?

    init(hash: String, length: Int, print: String?) {
        self.hash = hash.lowercased()
        self.length = length
        self.print = print
    }

    init?(_ obj: [String: Any]) {
        guard let hash = obj["Hash"] as? String, Wire.isSHA256Hex(hash) else { return nil }
        self.init(hash: hash, length: (obj["Length"] as? NSNumber)?.intValue ?? 0, print: obj["Print"] as? String)
    }

    func jsonObject() -> [String: Any] {
        var obj: [String: Any] = ["Hash": hash, "Length": NSNumber(value: length)]
        if let print { obj["Print"] = print }
        return obj
    }
}

/// The synced-item history. Mirrors HistoryAccess.cs: 100-item cap,
/// oldest-first eviction, file blobs released with their entries.
public final class HistoryStore {
    /// A picture whose base64 is longer than this is kept in a file of its own
    /// (FileStore's inline folder), not in history.json, and held here with an
    /// empty Content (see `withContent`). Every change rewrites history.json
    /// whole, and the Share extension reads it whole on its tight memory budget:
    /// with the pictures in it, that was tens of megabytes each time. Local only
    /// - on the wire every picture still goes inline, whole.
    static let inlineLimit = 32 * 1024

    private let file: JSONFile
    private let fileStore: FileStore
    private let lock: StoreLock
    private var stamp: FileStamp?
    /// Pictures kept out of history.json have an empty Content here (see `refs`).
    private(set) public var entries: [ClipboardEntry] = [] {
        didSet {
            sortedCache = nil
            sortedIdentitiesCache = nil
        }
    }
    /// The pictures kept out of history.json, by entry identity.
    private var refs: [String: InlineRef] = [:]
    /// `newestFirst`, until the entries change: every snapshot asks for it.
    private var sortedCache: [ClipboardEntry]?
    /// `newestFirstIdentities`, until the entries change.
    private var sortedIdentitiesCache: [String]?

    public init(directory: URL, fileStore: FileStore) {
        self.fileStore = fileStore
        file = JSONFile(url: directory.appendingPathComponent("history.json"))
        lock = StoreLock.shared(for: directory)
        load()
    }

    /// Re-reads the file if it changed (see TrustStore.reload).
    public func reload() {
        lock.withLock {
            if file.stamp() != stamp { load() }
        }
    }

    /// Reads both forms: a picture inline (every older build), or in a file of
    /// its own. An entry whose picture file is gone is left out - it could be
    /// neither shown nor sent, and a peer that has it sends it again.
    private func load() {
        var loaded: [ClipboardEntry] = []
        var found: [String: InlineRef] = [:]
        for obj in file.read() as? [[String: Any]] ?? [] {
            guard let entry = ClipboardEntry.from(obj) else { continue }
            if let raw = obj["ContentRef"] as? [String: Any], entry.content.isEmpty {
                guard let ref = InlineRef(raw), fileStore.hasInline(ref.hash) else { continue }
                found[Self.identity(of: entry)] = ref
            }
            loaded.append(entry)
        }
        entries = loaded
        refs = found
        stamp = file.stamp()
    }

    /// Lock, catch up with the other process if it wrote meanwhile, mutate, save.
    private func mutate<T>(_ body: () -> (T, Bool)) -> T {
        lock.withLock {
            if file.stamp() != stamp { load() }
            let (result, changed) = body()
            if changed { save() }
            stamp = file.stamp()
            return result
        }
    }

    /// The entry as it goes on the wire: with its picture read back in, when
    /// that is kept out of history.json; any other entry as it is. Nil when
    /// the picture's file can't be read.
    public func withContent(_ entry: ClipboardEntry) -> ClipboardEntry? {
        guard entry.content.isEmpty, let ref = refs[Self.identity(of: entry)] else { return entry }
        guard let text = fileStore.readInline(ref.hash) else { return nil }
        var full = entry
        full.content = text
        return full
    }

    /// `withContent` of each, leaving out any whose picture can't be read.
    public func withContent(_ entries: [ClipboardEntry]) -> [ClipboardEntry] {
        entries.compactMap { withContent($0) }
    }

    /// The file holding the base64 text of an entry's picture, when it is kept
    /// out of history.json: the UI reads (memory-maps) it from there.
    /// `identity` is the entry's `identity(of:)` when the caller has it.
    public func inlineURL(for entry: ClipboardEntry, identity: String? = nil) -> URL? {
        guard entry.content.isEmpty, let ref = refs[identity ?? Self.identity(of: entry)] else { return nil }
        return fileStore.inlineURL(for: ref.hash)
    }

    /// ContentPrint.key of a history entry, without reading a picture kept out
    /// of history.json back in. `identity` as for `inlineURL`.
    public func contentKey(of entry: ClipboardEntry, identity: String? = nil) -> String? {
        if entry.content.isEmpty, let ref = refs[identity ?? Self.identity(of: entry)] { return ref.print }
        return ContentPrint.key(of: entry)
    }

    /// The SHA-256 (lowercase) naming every picture file the history uses.
    var inlineHashes: Set<String> { Set(refs.values.map(\.hash)) }

    /// Moves the big pictures an older build kept inline into files of their
    /// own now, rather than with the next change.
    public func moveBigPicturesOut() {
        mutate { ((), entries.contains(where: Self.belongsApart)) }
    }

    /// Identity for dedup: who, when (canonicalised, so a Windows-trimmed copy
    /// of an entry matches the original), what kind, and the signature.
    public static func identity(of entry: ClipboardEntry) -> String {
        let ts = DotNetTimestamp.canonical(entry.timestamp) ?? entry.timestamp
        return "\(entry.deviceId)|\(ts)|\(entry.type)|\(entry.signature ?? "")"
    }

    public func contains(_ entry: ClipboardEntry) -> Bool {
        let id = Self.identity(of: entry)
        return entries.contains { Self.identity(of: $0) == id }
    }

    /// True only when the entry was genuinely new. Callers use that to decide
    /// whether to apply it - saying true for a duplicate would bounce the
    /// same item between peers forever.
    @discardableResult
    public func add(_ entry: ClipboardEntry, protecting: Set<String> = []) -> Bool {
        !add(contentsOf: [entry], protecting: protecting).isEmpty
    }

    /// Adds every entry not already present (by identity, also within the
    /// batch), trims once and saves once. Returns the new entries that are
    /// still in history after trimming - one evicted straight away by the
    /// 100-item cap isn't "new" in any useful sense. `protecting` names entries
    /// (by identity) the trim must spare while any other one can go instead: the
    /// item a reconnect put on the clipboard, which may be older than the rest.
    @discardableResult
    public func add(contentsOf batch: [ClipboardEntry], protecting: Set<String> = []) -> [ClipboardEntry] {
        mutate {
            var known = Set(entries.map(Self.identity(of:)))
            var added: [ClipboardEntry] = []
            for entry in batch where known.insert(Self.identity(of: entry)).inserted {
                entries.append(entry)
                added.append(entry)
            }
            guard !added.isEmpty else { return ([], false) }
            trim(protecting: protecting)
            let survivors = Set(entries.map(Self.identity(of:)))
            return (added.filter { survivors.contains(Self.identity(of: $0)) }, true)
        }
    }

    public func remove(identity: String) {
        mutate {
            guard let index = entries.firstIndex(where: { Self.identity(of: $0) == identity }) else { return ((), false) }
            let removed = entries.remove(at: index)
            releaseBlobIfUnreferenced(removed)
            return ((), true)
        }
    }

    /// Several entries in one write.
    public func remove(identities: Set<String>) {
        guard !identities.isEmpty else { return }
        mutate {
            let removed = entries.filter { identities.contains(Self.identity(of: $0)) }
            guard !removed.isEmpty else { return ((), false) }
            entries.removeAll { identities.contains(Self.identity(of: $0)) }
            removed.forEach(releaseBlobIfUnreferenced)
            return ((), true)
        }
    }

    public func clear() {
        mutate {
            let old = entries
            entries.removeAll()
            old.forEach(releaseBlobIfUnreferenced)
            return ((), true)
        }
    }

    /// Newest first, chronologically (not by raw string - see DotNetTimestamp).
    /// Sorted once per change, not on every call.
    public var newestFirst: [ClipboardEntry] {
        if let sortedCache { return sortedCache }
        let result = entries.sorted { DotNetTimestamp.isEarlier($1.timestamp, than: $0.timestamp) }
        sortedCache = result
        return result
    }

    /// `identity(of:)` of each of `newestFirst`, in the same order. Worked out
    /// once per change: every snapshot needs each identity several times, and
    /// each one canonicalises a timestamp.
    public var newestFirstIdentities: [String] {
        if let sortedIdentitiesCache { return sortedIdentitiesCache }
        let result = newestFirst.map(Self.identity(of:))
        sortedIdentitiesCache = result
        return result
    }

    public var newest: ClipboardEntry? { newestFirst.first }

    /// Drops the oldest entries by timestamp down to the cap - but not the
    /// protected ones, unless nothing else is left.
    private func trim(protecting: Set<String> = []) {
        while entries.count > Wire.historyCap {
            var oldest: Int?
            for i in entries.indices where !protecting.contains(Self.identity(of: entries[i])) {
                if let current = oldest, !DotNetTimestamp.isEarlier(entries[i].timestamp, than: entries[current].timestamp) { continue }
                oldest = i
            }
            releaseBlobIfUnreferenced(entries.remove(at: oldest ?? 0))
        }
    }

    /// Only drops the blob when no remaining entry still points at the same
    /// bytes (two devices can sync the same file under two entries). Its
    /// human-named copies go with it: each is an APFS clone that keeps all the
    /// bytes, however big, once the blob itself is gone.
    private func releaseBlobIfUnreferenced(_ entry: ClipboardEntry) {
        guard entry.type == Wire.EntryType.file, let payload = FilePayload.parse(entry.content) else { return }
        let key = FileStore.key(payload.fileHash)
        let stillUsed = entries.contains { other in
            other.type == Wire.EntryType.file && FilePayload.parse(other.content).map { FileStore.key($0.fileHash) } == key
        }
        if !stillUsed {
            fileStore.delete(payload.fileHash)
            fileStore.removeExport(payload.fileHash)
        }
    }

    private func save() {
        movePicturesApart()
        file.write(entries.map { entry -> [String: Any] in
            var obj = entry.jsonObject()
            if entry.content.isEmpty, let ref = refs[Self.identity(of: entry)] { obj["ContentRef"] = ref.jsonObject() }
            return obj
        })
    }

    /// A signed picture over `inlineLimit`, still inline. (An unsigned one
    /// stays inline: its tombstone key is made from its content.)
    private static func belongsApart(_ entry: ClipboardEntry) -> Bool {
        entry.type == Wire.EntryType.image && !(entry.signature ?? "").isEmpty && entry.content.utf8.count > inlineLimit
    }

    /// Before each save: every big picture still inline - a new one, or one an
    /// older build stored - goes to a file of its own, and the files of
    /// pictures no entry uses any more go. One that can't be written stays
    /// inline, and is saved that way.
    private func movePicturesApart() {
        for index in entries.indices where Self.belongsApart(entries[index]) {
            let entry = entries[index]
            let hash = ContentHash.sha256Hex(Data(entry.content.utf8))
            if !fileStore.hasInline(hash) {
                do { try fileStore.writeInline(entry.content, hash: hash) } catch { continue }
            }
            refs[Self.identity(of: entry)] = InlineRef(hash: hash, length: entry.content.utf8.count, print: ContentPrint.key(of: entry))
            entries[index].content = ""
        }
        let live = Set(entries.map(Self.identity(of:)))
        let gone = refs.filter { !live.contains($0.key) }
        guard !gone.isEmpty else { return }
        refs = refs.filter { live.contains($0.key) }
        let used = inlineHashes
        for ref in gone.values where !used.contains(ref.hash) {
            fileStore.deleteInline(ref.hash)
        }
    }
}

// MARK: - Deleted-entries store

/// Tombstones for items the user deleted or cleared on this device, or that a
/// version 2 peer told us it deleted, so no peer - an older one resends its
/// whole history on every connect - can bring them back. They are what the
/// history_head's `Deleted` list is made of; a deletion is also sent to the
/// version 2 peers that are connected (`delete`). Windows keeps the same list in
/// deleted{label}.json. Capped, oldest dropped first.
public final class DeletedStore {
    public static let cap = 2000

    private struct Tombstone {
        let key: String
        /// Milliseconds since the epoch.
        let deletedAt: Int64
    }

    private let file: JSONFile
    private let lock: StoreLock
    /// Oldest first.
    private var tombstones: [Tombstone] = []
    private var keys: Set<String> = []
    private var stamp: FileStamp?

    public init(directory: URL) {
        file = JSONFile(url: directory.appendingPathComponent("deleted_entries.json"))
        lock = StoreLock.shared(for: directory)
        load()
    }

    /// What an entry is remembered by: its signature, exactly as stored.
    /// Every synced entry has one; the fallback only covers unsigned ones.
    public static func key(of entry: ClipboardEntry) -> String {
        if let signature = entry.signature, !signature.isEmpty { return signature }
        return "\(entry.deviceId)|\(entry.type)|\(entry.timestamp)|\(ContentHash.sha256Hex(Data(entry.content.utf8)))"
    }

    public var count: Int { tombstones.count }

    /// Re-reads the file if it changed (see TrustStore.reload).
    public func reload() {
        lock.withLock {
            if file.stamp() != stamp { load() }
        }
    }

    public func contains(_ entry: ClipboardEntry) -> Bool {
        removingDeleted([entry]).isEmpty
    }

    /// The keys (see `key(of:)`) that are NOT remembered as deleted. A
    /// history_head lists keys, not entries.
    public func removingDeletedKeys(_ wanted: [String]) -> [String] {
        if file.stamp() != stamp { reload() }
        guard !keys.isEmpty else { return wanted }
        return wanted.filter { !keys.contains($0) }
    }

    /// The entries that were NOT deleted here. Costs one stat per call; the
    /// file is re-read only when the other process (the app, for the Share
    /// extension's node) changed it meanwhile.
    public func removingDeleted(_ entries: [ClipboardEntry]) -> [ClipboardEntry] {
        if file.stamp() != stamp { reload() }
        guard !keys.isEmpty else { return entries }
        return entries.filter { !keys.contains(Self.key(of: $0)) }
    }

    /// The latest `limit` tombstone keys, most recently deleted first.
    public func recentKeys(limit: Int) -> [String] {
        if file.stamp() != stamp { reload() }
        return tombstones.suffix(limit).reversed().map(\.key)
    }

    /// Keys a peer deleted, oldest deletion first (so the order here stays the
    /// order they happened in). Unlike `add`, one already remembered keeps its
    /// place: a peer's list must not make an old tombstone look new.
    public func addRemote(keys: [String]) {
        lock.withLock {
            if file.stamp() != stamp { load() }
            var seen = Set(tombstones.map(\.key))
            let now = Int64((Date().timeIntervalSince1970 * 1000).rounded())
            var changed = false
            for key in keys where !key.isEmpty && seen.insert(key).inserted {
                tombstones.append(Tombstone(key: key, deletedAt: now))
                changed = true
            }
            guard changed else { return }
            if tombstones.count > Self.cap {
                tombstones.removeFirst(tombstones.count - Self.cap)
            }
            self.keys = Set(tombstones.map(\.key))
            save()
            stamp = file.stamp()
        }
    }

    /// Remembers these entries as deleted now. One deleted again moves up to
    /// newest, so the cap evicts it last.
    public func add(_ entries: [ClipboardEntry]) {
        let added = entries.map(Self.key(of:))
        guard !added.isEmpty else { return }
        let now = Int64((Date().timeIntervalSince1970 * 1000).rounded())
        lock.withLock {
            if file.stamp() != stamp { load() }
            let addedSet = Set(added)
            tombstones.removeAll { addedSet.contains($0.key) }
            var seen = Set<String>()
            for key in added where seen.insert(key).inserted {
                tombstones.append(Tombstone(key: key, deletedAt: now))
            }
            if tombstones.count > Self.cap {
                tombstones.removeFirst(tombstones.count - Self.cap)
            }
            keys = Set(tombstones.map(\.key))
            save()
            stamp = file.stamp()
        }
    }

    private func load() {
        let raw = file.read() as? [[String: Any]] ?? [] // corrupt -> start empty
        tombstones = raw.compactMap { obj -> Tombstone? in
            guard let key = obj["Key"] as? String, !key.isEmpty else { return nil }
            return Tombstone(key: key, deletedAt: (obj["DeletedAt"] as? NSNumber)?.int64Value ?? 0)
        }
        keys = Set(tombstones.map(\.key))
        stamp = file.stamp()
    }

    private func save() {
        file.write(tombstones.map { tombstone -> [String: Any] in
            ["Key": tombstone.key, "DeletedAt": NSNumber(value: tombstone.deletedAt)]
        })
    }
}
