import Foundation

// Which devices the Synced list can be narrowed to (the device chips under its
// title), and the list narrowed to one of them. Plain values and functions, no
// UI, so CoreTests cover them. A port of HarmonyOS synced/DeviceSources.ets.
//
// The order never depends on anything that changes on its own (connection
// state, the last beacon, arrival order): a device coming online or going away
// never makes the chips jump.

/// A device this one knows of, for the order of the chips: whether it is
/// paired here, and the name the Devices tab gives it.
public struct KnownDevice: Equatable {
    public let id: String
    public let name: String?
    public let trusted: Bool

    public init(id: String, name: String?, trusted: Bool) {
        self.id = id
        self.name = name
        self.trusted = trusted
    }
}

/// One chip: All, this device, or another one.
public struct DeviceChoice: Identifiable, Equatable {
    public enum Kind: Equatable { case all, own, peer }

    public let id: String
    public let kind: Kind
    /// The device's name for a peer; empty for All and this device, whose
    /// words the UI chooses.
    public let label: String
    /// Connected right now: the chip shows a dot. Never moves a chip.
    public let online: Bool

    public init(id: String, kind: Kind, label: String, online: Bool) {
        self.id = id
        self.kind = kind
        self.label = label
        self.online = online
    }
}

public enum DeviceSources {
    /// The filter id that means "every device".
    public static let all = ""

    /// The ids to pick from, in order: All, then this device when it made any
    /// of the items, then every other device that made one or is paired here
    /// (paired before unpaired, named before unnamed, then by name, then by
    /// id). A device that is neither paired nor in the list is left out, and
    /// so is this device when it made nothing. `itemDeviceIds` are the items'
    /// signer keys, in any order.
    public static func sources(itemDeviceIds: [String], ownId: String, known: [KnownDevice]) -> [String] {
        let withItems = Set(itemDeviceIds)
        var peers: [String: KnownDevice] = [:]
        for device in known {
            if device.id == ownId || device.id == all { continue }
            if !device.trusted && !withItems.contains(device.id) { continue }
            // A paired record wins over an unpaired one for the same key.
            if let seen = peers[device.id], seen.trusted || !device.trusted { continue }
            peers[device.id] = device
        }
        for id in withItems where id != ownId && id != all && peers[id] == nil {
            peers[id] = KnownDevice(id: id, name: nil, trusted: false)
        }
        var result = [all]
        if ownId != all && withItems.contains(ownId) { result.append(ownId) }
        result.append(contentsOf: peers.values.sorted(by: knownOrder).map(\.id))
        return result
    }

    /// Whether there is anything to choose: two devices or more besides All.
    /// With one device, All and that device would show the same list.
    public static func offersChoice(_ sources: [String]) -> Bool {
        sources.filter { $0 != all }.count >= 2
    }

    /// The filter in effect: the one picked while its device is still a
    /// source, else All (the device was unpaired, or its last item went).
    public static func resolve(_ filterId: String, in sources: [String]) -> String {
        filterId != all && sources.contains(filterId) ? filterId : all
    }

    /// The items one device made, in their order. All gives the list as is.
    public static func filter(_ items: [SyncedItem], by filterId: String) -> [SyncedItem] {
        guard filterId != all else { return items }
        return items.filter { $0.entry.deviceId == filterId }
    }

    /// The session blocks for a narrowed list: each keeps only the members
    /// still in `items`, and stops waiting for members on their way (they may
    /// come from another device), so a stack never counts a card it hides.
    public static func blocks(_ blocks: [BatchGroup], keeping items: [SyncedItem]) -> [BatchGroup] {
        let kept = Set(items.map(\.id))
        return blocks.compactMap { block in
            let members = block.memberIDs.filter { kept.contains($0) }
            guard !members.isEmpty else { return nil }
            let front = block.frontID.flatMap { members.contains($0) ? $0 : nil }
            return BatchGroup(id: block.id, memberIDs: members, expectedSize: nil, frontID: front, isOpen: block.isOpen)
        }
    }

    /// The chips for a snapshot: one per source, in order, with the name and
    /// online state of each peer. Empty when there is nothing to choose.
    public static func choices(for snapshot: EngineSnapshot) -> [DeviceChoice] {
        let known = snapshot.devices.map { KnownDevice(id: $0.deviceId, name: $0.name, trusted: $0.trusted) }
        let ids = sources(itemDeviceIds: snapshot.items.map(\.entry.deviceId), ownId: snapshot.ownDeviceId, known: known)
        guard offersChoice(ids) else { return [] }
        let online = Set(snapshot.devices.filter(\.connected).map(\.deviceId))
        return ids.map { id in
            if id == all { return DeviceChoice(id: id, kind: .all, label: "", online: false) }
            if id == snapshot.ownDeviceId { return DeviceChoice(id: id, kind: .own, label: "", online: false) }
            return DeviceChoice(id: id, kind: .peer, label: snapshot.name(for: id), online: online.contains(id))
        }
    }

    private static func knownOrder(_ a: KnownDevice, _ b: KnownDevice) -> Bool {
        if a.trusted != b.trusted { return a.trusted }
        switch (a.name, b.name) {
        case let (.some(x), .some(y)):
            let order = x.caseInsensitiveCompare(y)
            if order != .orderedSame { return order == .orderedAscending }
        case (.some, .none):
            return true
        case (.none, .some):
            return false
        case (.none, .none):
            break
        }
        return DeviceOrder.isOrdinallyLess(a.id, b.id)
    }
}
