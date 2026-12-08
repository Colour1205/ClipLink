import XCTest
@testable import ClipLinkCore

/// The optional, unsigned `Batch` of an entry (docs/protocol.md "Items copied
/// together"): how it is read, kept, passed on and written, and which items of
/// one action are tagged.
final class EntryBatchTests: XCTestCase {

    private var directories: [URL] = []

    override func tearDown() {
        directories.forEach { try? FileManager.default.removeItem(at: $0) }
        directories.removeAll()
        super.tearDown()
    }

    private func makeDirectory() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cliplink-batch-\(UUID().uuidString)")
        directories.append(dir)
        return dir
    }

    private func parse(_ json: String) -> EntryBatch? {
        EntryBatch.parse(WireJSON.object(json))
    }

    // MARK: - Reading

    func testAWellFormedBatchIsRead() {
        XCTAssertEqual(parse(#"{"Id":"q9V0n1uZ3m0Q6cX2bS8kTw==","Index":0,"Count":2}"#),
                       EntryBatch(id: "q9V0n1uZ3m0Q6cX2bS8kTw==", index: 0, count: 2))
        XCTAssertEqual(parse(#"{"Id":"a","Index":99,"Count":100}"#), EntryBatch(id: "a", index: 99, count: 100), "up to the history cap")
        XCTAssertEqual(parse("{\"Id\":\"\(String(repeating: "x", count: 64))\",\"Index\":1,\"Count\":3}")?.index, 1, "an Id of 64 characters")
    }

    func testAnythingElseIsNoBatch() {
        XCTAssertNil(EntryBatch.parse(nil))
        XCTAssertNil(EntryBatch.parse("batch"), "not an object")
        XCTAssertNil(EntryBatch.parse(NSNull()))
        XCTAssertNil(parse(#"{"Index":0,"Count":2}"#), "no Id")
        XCTAssertNil(parse(#"{"Id":"","Index":0,"Count":2}"#), "an empty Id")
        XCTAssertNil(parse("{\"Id\":\"\(String(repeating: "x", count: 65))\",\"Index\":0,\"Count\":2}"), "an Id over 64 characters")
        XCTAssertNil(parse(#"{"Id":7,"Index":0,"Count":2}"#), "an Id that is not a string")
        XCTAssertNil(parse(#"{"Id":"a","Index":"0","Count":2}"#), "an Index that is not a number")
        XCTAssertNil(parse(#"{"Id":"a","Index":0,"Count":true}"#), "a Count that is a boolean")
        XCTAssertNil(parse(#"{"Id":"a","Index":0.5,"Count":2}"#), "a fraction")
        XCTAssertNil(parse(#"{"Id":"a","Index":0,"Count":1}"#), "a group of one")
        XCTAssertNil(parse(#"{"Id":"a","Index":0,"Count":101}"#), "more than the history cap")
        XCTAssertNil(parse(#"{"Id":"a","Index":2,"Count":2}"#), "an Index past the group")
        XCTAssertNil(parse(#"{"Id":"a","Index":-1,"Count":2}"#), "a negative Index")
        XCTAssertNil(parse(#"{"Id":"a","Index":0,"Count":9999999999999}"#), "a Count out of range")
    }

    // MARK: - On the entry

    func testAnEntryKeepsItsBatchOnTheWayInAndOut() throws {
        let peer = SoftwareIdentity()
        var entry = try EntrySigning.sign(content: "part", type: Wire.EntryType.text, identity: peer)
        entry.batch = EntryBatch(id: "group", index: 1, count: 3)

        let object = try XCTUnwrap(WireJSON.object(entry.jsonString()))
        let batch = try XCTUnwrap(object["Batch"] as? [String: Any])
        XCTAssertEqual(batch["Id"] as? String, "group")
        XCTAssertEqual((batch["Index"] as? NSNumber)?.intValue, 1)
        XCTAssertEqual((batch["Count"] as? NSNumber)?.intValue, 3)

        let parsed = try XCTUnwrap(ClipboardEntry.parse(entry.jsonString()))
        XCTAssertEqual(parsed.batch, entry.batch)
        XCTAssertEqual(ClipboardEntry.parseList(ClipboardEntry.listJSONString([entry]))?.first?.batch, entry.batch, "in a history_batch too")
        XCTAssertEqual(EntrySigning.verified(parsed)?.batch, entry.batch, "not signed: the signature still checks, and the batch stays")
    }

    func testAnEntryWithoutABatchWritesNone() throws {
        let entry = try EntrySigning.sign(content: "alone", type: Wire.EntryType.text, identity: SoftwareIdentity())
        XCTAssertFalse(entry.jsonString().contains("Batch"), "left out for a single item")
        XCTAssertNil(ClipboardEntry.parse(entry.jsonString())?.batch)
    }

    func testABadBatchCostsNothingButItself() throws {
        let entry = try EntrySigning.sign(content: "kept", type: Wire.EntryType.text, identity: SoftwareIdentity())
        var object = entry.jsonObject()
        object["Batch"] = ["Id": "a", "Index": 5, "Count": 2] as [String: Any]
        let parsed = try XCTUnwrap(ClipboardEntry.from(object), "the entry is still kept")
        XCTAssertNil(parsed.batch)
        XCTAssertNotNil(EntrySigning.verified(parsed))
    }

    func testTheBatchIsNotPartOfTheKeyOrOfEquality() throws {
        let plain = try EntrySigning.sign(content: "same", type: Wire.EntryType.text, identity: SoftwareIdentity())
        var tagged = plain
        tagged.batch = EntryBatch(id: "g", index: 0, count: 2)
        XCTAssertEqual(plain, tagged)
        XCTAssertEqual(plain.hashValue, tagged.hashValue)
        XCTAssertEqual(HistoryStore.identity(of: plain), HistoryStore.identity(of: tagged))
        XCTAssertEqual(DeletedStore.key(of: plain), DeletedStore.key(of: tagged))

        let dir = makeDirectory()
        let store = HistoryStore(directory: dir, fileStore: FileStore(directory: dir))
        XCTAssertTrue(store.add(tagged))
        XCTAssertFalse(store.add(plain), "the same entry, kept once")
    }

    func testTheHistoryKeepsTheBatchAcrossARestart() throws {
        var entry = try EntrySigning.sign(content: "stored", type: Wire.EntryType.text, identity: SoftwareIdentity())
        entry.batch = EntryBatch(id: "kept", index: 0, count: 2)
        let dir = makeDirectory()
        HistoryStore(directory: dir, fileStore: FileStore(directory: dir)).add(entry)
        let reread = HistoryStore(directory: dir, fileStore: FileStore(directory: dir))
        XCTAssertEqual(reread.entries.first?.batch, entry.batch, "and so it is passed on as it came")
    }

    // MARK: - Tagging what goes out together

    func testASingleItemIsNotTagged() {
        XCTAssertEqual(EntryBatch.tags(count: 1, id: "a"), [nil])
        XCTAssertEqual(EntryBatch.tags(count: 0, id: "a"), [])
    }

    func testEveryItemOfASmallGroupIsTaggedInOrderWithTheSameId() {
        XCTAssertEqual(EntryBatch.tags(count: 3, id: "a"), [
            EntryBatch(id: "a", index: 0, count: 3),
            EntryBatch(id: "a", index: 1, count: 3),
            EntryBatch(id: "a", index: 2, count: 3),
        ])
    }

    func testOnlyTheLast100OfABiggerGroupAreTagged() {
        let tags = EntryBatch.tags(count: 105, id: "a")
        XCTAssertEqual(tags.count, 105)
        XCTAssertTrue(tags.prefix(5).allSatisfy { $0 == nil }, "the first 5 go out without one")
        XCTAssertEqual(tags[5], EntryBatch(id: "a", index: 0, count: 100))
        XCTAssertEqual(tags[104], EntryBatch(id: "a", index: 99, count: 100))
        XCTAssertTrue(tags.compactMap { $0 }.allSatisfy(\.isValid))
    }

    func testAReceiverThatKeepsFewerGetsOnlyThatMany() {
        let tags = EntryBatch.tags(count: 30, id: "a", kept: 25)
        XCTAssertEqual(tags.compactMap { $0 }.count, 25)
        XCTAssertEqual(tags[5]?.index, 0)
        XCTAssertEqual(tags[29]?.count, 25)
        XCTAssertEqual(EntryBatch.tags(count: 5, id: "a", kept: 1), [nil, nil, nil, nil, nil], "fewer than 2 would be tagged")
    }

    /// A shared item every device has already is not sent: it gets no tag and
    /// is not counted, so receivers do not wait for it.
    func testAnItemTheFilterSkipsIsNeitherTaggedNorCounted() {
        XCTAssertEqual(EntryBatch.tags(prints: ["t:a", "t:known", nil], skipping: ["t:known"], id: "a"), [
            EntryBatch(id: "a", index: 0, count: 2),
            nil,
            EntryBatch(id: "a", index: 1, count: 2),
        ])
        XCTAssertEqual(EntryBatch.tags(prints: ["t:a", "t:a", "t:b"], skipping: [], id: "a").map { $0?.index }, [0, nil, 1], "a repeat is skipped too")
        XCTAssertEqual(EntryBatch.tags(prints: ["t:known", "t:a"], skipping: ["t:known"], id: "a"), [nil, nil], "one item left is not a batch")
        XCTAssertEqual(EntryBatch.tags(prints: [nil, nil], skipping: [], id: "a"), EntryBatch.tags(count: 2, id: "a"), "files count as sent")
    }

    func testANewIdIs16RandomBytesAsBase64() throws {
        let one = EntryBatch.newID()
        XCTAssertEqual(try XCTUnwrap(Data(base64Encoded: one)).count, 16)
        XCTAssertLessThanOrEqual(one.count, EntryBatch.maxIdLength)
        XCTAssertNotEqual(one, EntryBatch.newID())
    }
}
