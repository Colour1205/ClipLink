import Foundation

/// The optional, unsigned `Batch` of an entry: one user action sent `count`
/// entries together (several items shared at once), and this one is number
/// `index` of them. A receiver puts the whole set on its clipboard in one
/// write instead of each one replacing the last. Like `Name` it is a hint,
/// not content: outside the signature, the key and every duplicate check, and
/// an invalid one reads as no batch without costing the entry. Mirrors
/// Windows' BatchTag.cs and HarmonyOS' EntryBatch.ets.
public struct EntryBatch: Equatable, Hashable {
    public static let minCount = 2
    /// A receiver keeps only its newest `Wire.historyCap` items: a member it
    /// has trimmed can't go on its clipboard.
    public static let maxCount = Wire.historyCap
    public static let maxIdLength = 64
    static let idBytes = 16

    public let id: String
    public let index: Int
    public let count: Int

    public init(id: String, index: Int, count: Int) {
        self.id = id
        self.index = index
        self.count = count
    }

    public var isValid: Bool {
        !id.isEmpty && id.count <= Self.maxIdLength
            && count >= Self.minCount && count <= Self.maxCount
            && index >= 0 && index < count
    }

    public func jsonObject() -> [String: Any] {
        ["Id": id, "Index": NSNumber(value: index), "Count": NSNumber(value: count)]
    }

    /// The batch as this device keeps it, or nil for none, for anything that
    /// is not an object with a string `Id` and whole numbers `Index` and
    /// `Count`, and for anything out of bounds.
    public static func parse(_ raw: Any?) -> EntryBatch? {
        guard let obj = raw as? [String: Any],
              let id = obj["Id"] as? String,
              let index = wholeNumber(obj["Index"]),
              let count = wholeNumber(obj["Count"])
        else { return nil }
        let batch = EntryBatch(id: id, index: index, count: count)
        return batch.isValid ? batch : nil
    }

    /// A JSON number without a fraction, in Int range; not a boolean (which
    /// JSONSerialization also hands back as an NSNumber).
    static func wholeNumber(_ raw: Any?) -> Int? {
        guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let value = number.doubleValue
        guard value.isFinite, value == value.rounded(), abs(value) <= Double(Int32.max) else { return nil }
        return number.intValue
    }

    /// One tag per item of an action that sends `count` entries, in the order
    /// they go out. Only the last `kept` (at most `maxCount`) are tagged, all
    /// with the same `id`: a receiver keeps only its newest history items, and
    /// a member it has trimmed can't go on its clipboard. Nils for the rest,
    /// and for all of them when fewer than `minCount` would be tagged. The same
    /// rule as HarmonyOS batchTags and Windows BatchTag.For.
    public static func tags(count: Int, id: String, kept: Int = Wire.historyCap) -> [EntryBatch?] {
        var tags = [EntryBatch?](repeating: nil, count: max(count, 0))
        let tagged = min(count, kept, maxCount)
        guard tagged >= minCount else { return tags }
        for index in 0..<tagged {
            tags[count - tagged + index] = EntryBatch(id: id, index: index, count: tagged)
        }
        return tags
    }

    /// `tags(count:id:kept:)` for a send that skips what every device has
    /// already (see SendFilter): `prints` holds one print per item, in the
    /// order they go out, nil when it is only known once the item is read (a
    /// file, counted as sent). An item whose print is in `skipped`, or repeats
    /// an earlier item's, is not sent and gets no tag, so the count receivers
    /// wait for is the number that really goes out.
    public static func tags(prints: [String?], skipping skipped: Set<String>, id: String, kept: Int = Wire.historyCap) -> [EntryBatch?] {
        var seen = skipped
        let sent = prints.indices.filter { index in
            guard let print = prints[index] else { return true }
            return seen.insert(print).inserted
        }
        var tags = [EntryBatch?](repeating: nil, count: prints.count)
        for (position, tag) in Self.tags(count: sent.count, id: id, kept: kept).enumerated() {
            tags[sent[position]] = tag
        }
        return tags
    }

    /// 16 random bytes as Base64: a fresh `id` for one action.
    public static func newID() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<idBytes).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return Data(bytes).base64EncodedString()
    }
}
