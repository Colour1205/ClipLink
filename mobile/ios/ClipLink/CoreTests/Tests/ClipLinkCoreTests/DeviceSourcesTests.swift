import XCTest
@testable import ClipLinkCore

/// The devices the Synced list can be narrowed to, and the narrowed list: the
/// same rules as HarmonyOS DeviceSources.test.ets.
final class DeviceSourcesTests: XCTestCase {

    func testListsAllThenThisDeviceThenPairedAndListedDevices() {
        let ids = ["own", "stranger", "pc"]
        let sources = DeviceSources.sources(itemDeviceIds: ids, ownId: "own",
                                            known: [paired("pc", "Desk PC"), paired("tab", "Tablet")])
        XCTAssertEqual(sources, ["", "own", "pc", "tab", "stranger"])
    }

    func testLeavesThisDeviceOutWhenItMadeNothing() {
        XCTAssertEqual(DeviceSources.sources(itemDeviceIds: ["pc"], ownId: "own", known: [paired("pc")]), ["", "pc"])
    }

    func testLeavesAnUnpairedDeviceWithoutItemsOut() {
        let known = [KnownDevice(id: "gone", name: "Old", trusted: false), paired("pc")]
        XCTAssertEqual(DeviceSources.sources(itemDeviceIds: [], ownId: "own", known: known), ["", "pc"])
    }

    func testOrdersPairedByNameNamedFirstThenById() {
        let known = [paired("z1"), paired("k2", "beta"), paired("k1", "Alpha"), paired("a9")]
        XCTAssertEqual(DeviceSources.sources(itemDeviceIds: [], ownId: "own", known: known), ["", "k1", "k2", "a9", "z1"])
    }

    func testKeepsItsOrderWhateverOrderTheItemsArriveIn() {
        let known = [paired("pc", "PC"), paired("phone", "Phone")]
        let first = DeviceSources.sources(itemDeviceIds: ["phone", "pc"], ownId: "own", known: known)
        let later = DeviceSources.sources(itemDeviceIds: ["pc", "phone"], ownId: "own", known: known)
        XCTAssertEqual(first, later)
    }

    func testListsADeviceOnceWhenItIsBothPairedAndListed() {
        XCTAssertEqual(DeviceSources.sources(itemDeviceIds: ["pc", "pc"], ownId: "own", known: [paired("pc"), paired("pc")]), ["", "pc"])
    }

    func testAPairedRecordWinsOverAnUnpairedOneForTheSameKey() {
        let known = [KnownDevice(id: "pc", name: "Zed", trusted: false), paired("pc", "Zed"), paired("tab", "Tab")]
        XCTAssertEqual(DeviceSources.sources(itemDeviceIds: ["pc"], ownId: "own", known: known), ["", "tab", "pc"])
    }

    func testOffersAChoiceOnlyWithTwoDevicesOrMore() {
        XCTAssertFalse(DeviceSources.offersChoice([""]))
        XCTAssertFalse(DeviceSources.offersChoice(["", "own"]))
        XCTAssertTrue(DeviceSources.offersChoice(["", "own", "pc"]))
    }

    func testFallsBackToAllWhenTheDeviceIsNoLongerASource() {
        XCTAssertEqual(DeviceSources.resolve("pc", in: ["", "pc"]), "pc")
        XCTAssertEqual(DeviceSources.resolve("pc", in: ["", "own"]), "")
        XCTAssertEqual(DeviceSources.resolve("", in: [""]), "")
    }

    func testFiltersByDeviceKeepingTheOrder() {
        let items = [item("1", "pc"), item("2", "own"), item("3", "pc")]
        XCTAssertEqual(DeviceSources.filter(items, by: "pc").map(\.id), ["1", "3"])
        XCTAssertEqual(DeviceSources.filter(items, by: DeviceSources.all).map(\.id), ["1", "2", "3"])
    }

    func testANarrowedBlockKeepsOnlyItsShownMembersAndStopsWaiting() {
        let items = [item("1", "pc"), item("3", "pc")]
        let blocks = [
            BatchGroup(id: "g1", memberIDs: ["1", "2", "3"], expectedSize: 5, frontID: "2"),
            BatchGroup(id: "g2", memberIDs: ["4"]),
        ]
        let narrowed = DeviceSources.blocks(blocks, keeping: items)
        XCTAssertEqual(narrowed.map(\.id), ["g1"])
        XCTAssertEqual(narrowed[0].memberIDs, ["1", "3"])
        XCTAssertNil(narrowed[0].expectedSize)
        XCTAssertNil(narrowed[0].frontID)
    }

    func testChoicesNameEachPeerAndMarkTheOnlineOnes() {
        var snapshot = EngineSnapshot()
        snapshot.ownDeviceId = "own"
        snapshot.items = [item("1", "own"), item("2", "pc")]
        snapshot.devices = [device("pc", "Desk PC", connected: true), device("tab", "Tablet", connected: false)]
        snapshot.deviceNames = ["pc": "Desk PC", "tab": "Tablet"]
        let choices = DeviceSources.choices(for: snapshot)
        XCTAssertEqual(choices.map(\.id), ["", "own", "pc", "tab"])
        XCTAssertEqual(choices.map(\.kind), [.all, .own, .peer, .peer])
        XCTAssertEqual(choices[2].label, "Desk PC")
        XCTAssertTrue(choices[2].online)
        XCTAssertFalse(choices[3].online)
    }

    func testNoChoicesWithOnlyOneSource() {
        var snapshot = EngineSnapshot()
        snapshot.ownDeviceId = "own"
        snapshot.items = [item("1", "pc")]
        snapshot.devices = [device("pc", "Desk PC", connected: true)]
        XCTAssertTrue(DeviceSources.choices(for: snapshot).isEmpty)
    }

    // MARK: - Helpers

    private func paired(_ id: String, _ name: String? = nil) -> KnownDevice {
        KnownDevice(id: id, name: name, trusted: true)
    }

    private func device(_ id: String, _ name: String, connected: Bool) -> DeviceRow {
        DeviceRow(deviceId: id, name: name, trusted: true, connected: connected, addresses: [], lastSeen: nil, nearby: connected)
    }

    private func item(_ id: String, _ deviceId: String) -> SyncedItem {
        SyncedItem(
            id: id,
            entry: ClipboardEntry(content: id, type: Wire.EntryType.text, deviceId: deviceId, timestamp: "2026-10-13T14:20:05.1230000Z", signature: id),
            isOwn: deviceId == "own",
            kind: .text,
            filePayload: nil,
            fileAvailable: true,
            date: nil,
            sourceLabel: deviceId
        )
    }
}
