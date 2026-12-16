import Foundation
import UniformTypeIdentifiers

/// What another app drops can be read only while the drop is being taken:
/// a read started later (after a hop to a Task, say) finds the drop over and
/// gets nothing, so a photo dragged in from Photos came up empty ("Nothing
/// ClipLink can sync there."). `providers(_:)` starts every read at once,
/// inside the drop, and returns stand-ins that hand over what was read, so
/// ItemLoader can take its time with them as it does with a paste.
enum DropPrefetch {
    static func providers(_ sources: [NSItemProvider]) -> [NSItemProvider] {
        sources.map(prefetch)
    }

    /// The types ItemLoader may ask for, each read now: what the item is at
    /// its best (the first type), and a picture, link or text form if it has
    /// one. Text and links are small and read into memory; anything else
    /// (a photo, a file) is copied to a file of our own, as its own file is
    /// only there while its read's handler runs.
    private static func prefetch(_ source: NSItemProvider) -> NSItemProvider {
        let copy = NSItemProvider()
        copy.suggestedName = source.suggestedName
        let types = source.registeredTypeIdentifiers.compactMap(UTType.init)
        var picked: [UTType] = []
        for type in [types.first,
                     types.first { $0.conforms(to: .image) },
                     types.first { $0.conforms(to: .url) },
                     types.first { $0.conforms(to: .plainText) }] {
            if let type, !picked.contains(type) { picked.append(type) }
        }
        for type in picked {
            if type.conforms(to: .text) || type.conforms(to: .url) {
                let read = Pending<Data>()
                source.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
                    read.finish(data, error)
                }
                copy.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { completion in
                    read.wait { completion($0, $1) }
                    return nil
                }
            } else {
                let read = Pending<URL>()
                source.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                    guard let url else { return read.finish(nil, error) }
                    let kept = ItemLoader.tempURL(named: url.lastPathComponent)
                    do {
                        try FileManager.default.copyItem(at: url, to: kept)
                        read.finish(kept, nil)
                    } catch {
                        read.finish(nil, error)
                    }
                }
                copy.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [], visibility: .ownProcess) { completion in
                    read.wait { completion($0, false, $1) }
                    return nil
                }
            }
        }
        return copy
    }
}

/// One read, started before anyone asks for it: whoever asks gets its result
/// as soon as it is in, at once if it already is.
private final class Pending<Value> {
    private let lock = NSLock()
    private var result: (Value?, Error?)?
    private var waiters: [(Value?, Error?) -> Void] = []

    func finish(_ value: Value?, _ error: Error?) {
        lock.lock()
        result = (value, error)
        let waiting = waiters
        waiters = []
        lock.unlock()
        waiting.forEach { $0(value, error) }
    }

    func wait(_ body: @escaping (Value?, Error?) -> Void) {
        lock.lock()
        if let result {
            lock.unlock()
            body(result.0, result.1)
            return
        }
        waiters.append(body)
        lock.unlock()
    }
}
