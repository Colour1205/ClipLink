import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Items copied together on a peer (see EntryBatch), ready for ONE pasteboard
/// write: one pasteboard item per member, in the order they were copied, and
/// every member's print (see LastWrite). Built off the main thread: pictures
/// are decoded and files read.
struct ClipboardGroup {
    enum Value {
        case text(String)
        case data(type: String, Data)
    }

    let values: [Value]
    let prints: Set<String>

    var pasteboardItems: [[String: Any]] {
        values.map { value -> [String: Any] in
            switch value {
            case .text(let text): return [UTType.utf8PlainText.identifier: text]
            case .data(let type, let data): return [type: data]
            }
        }
    }

    /// Nil when no member can go on the pasteboard. A file bigger than
    /// `maxFileBytes`, or one that can't be read, stays in Synced only, as it
    /// would arriving alone.
    static func make(_ members: [ReceivedMember], maxFileBytes: Int64) async -> ClipboardGroup? {
        await Task.detached(priority: .userInitiated) { () -> ClipboardGroup? in
            var values: [Value] = []
            var prints = Set<String>()
            for member in members {
                guard let (value, print) = Self.item(for: member, maxFileBytes: maxFileBytes) else { continue }
                values.append(value)
                prints.insert(print)
            }
            return values.isEmpty ? nil : ClipboardGroup(values: values, prints: prints)
        }.value
    }

    /// One member as a pasteboard item, and its print.
    private static func item(for member: ReceivedMember, maxFileBytes: Int64) -> (Value, String)? {
        let entry = member.entry
        switch entry.type {
        case Wire.EntryType.text:
            return (.text(entry.content), ContentPrint.text(entry.content))
        case Wire.EntryType.image:
            guard let data = Data(base64Encoded: entry.content) else { return nil }
            let type = (CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceGetType($0) } as String?) ?? UTType.png.identifier
            return (.data(type: type, data), ContentPrint.image(data))
        case Wire.EntryType.file:
            // The size of the bytes that are here, not the one the sender declared.
            guard let payload = FilePayload.parse(entry.content), let url = member.fileURL,
                  let print = ContentPrint.file(hash: payload.fileHash),
                  let size = ClipboardService.fileSize(at: url), size <= maxFileBytes,
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe)
            else { return nil }
            let type = UTType(filenameExtension: (payload.fileName as NSString).pathExtension) ?? .data
            return (.data(type: type.identifier, data), print)
        default:
            return nil
        }
    }
}
