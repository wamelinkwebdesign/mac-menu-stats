import Foundation

/// A disk seen before, kept so it can be shown as not connected.
public struct RememberedDisk: Sendable, Codable, Equatable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// One line in the panel for another disk.
public struct DiskRow: Sendable, Equatable, Identifiable {
    public enum State: Sendable, Equatable {
        /// Capacity is nil when the disk gave no usable reading.
        case connected(DiskReading?)
        case notConnected
        /// The last read did not finish, so this disk may have been connected since.
        case checking
    }

    public let id: String
    public let name: String
    public let state: State
}

public enum DiskRows {
    /// Connected disks first, then remembered disks that are not mounted now.
    /// While the list of disks is unknown, nothing is called not connected.
    /// `complete` is false when `mounted` is left over from an earlier read.
    public static func rows(
        mounted: [VolumeReading]?, remembered: [RememberedDisk], complete: Bool = true
    ) -> [DiskRow] {
        guard let mounted else { return [] }
        let absent = remembered
            .filter { disk in !mounted.contains { $0.id == disk.id } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return mounted.map { DiskRow(id: $0.id, name: $0.name, state: .connected($0.capacity)) }
            + absent.map { DiskRow(id: $0.id, name: $0.name, state: complete ? .notConnected : .checking) }
    }
}

/// Saves the remembered disks in preferences. It writes only when the list changes.
public final class RememberedDiskStore {
    public private(set) var disks: [RememberedDisk]
    private let defaults: UserDefaults
    private let limit: Int
    private static let key = "rememberedDisks"

    public init(defaults: UserDefaults = .standard, limit: Int = 8) {
        self.defaults = defaults
        self.limit = limit
        let saved = defaults.array(forKey: Self.key) as? [[String: String]] ?? []
        disks = saved.compactMap { entry in
            guard let id = entry["id"], let name = entry["name"] else { return nil }
            return RememberedDisk(id: id, name: name)
        }
    }

    /// Returns true when the list changed and was saved.
    @discardableResult
    public func remember(_ mounted: [VolumeReading]) -> Bool {
        save(Self.updated(disks, mounted: mounted, limit: limit))
    }

    @discardableResult
    public func forget(id: String) -> Bool {
        save(disks.filter { $0.id != id })
    }

    private func save(_ updated: [RememberedDisk]) -> Bool {
        guard updated != disks else { return false }
        disks = updated
        defaults.set(updated.map { ["id": $0.id, "name": $0.name] }, forKey: Self.key)
        return true
    }

    /// Adds new disks and follows renames. Over the limit, the oldest disks
    /// that are not mounted drop off first; mounted disks are never dropped,
    /// so the same mounted set always gives the same list.
    static func updated(_ remembered: [RememberedDisk], mounted: [VolumeReading], limit: Int) -> [RememberedDisk] {
        var result = remembered.map { disk in
            mounted.first { $0.id == disk.id }.map { RememberedDisk(id: disk.id, name: $0.name) } ?? disk
        }
        for volume in mounted where !result.contains(where: { $0.id == volume.id }) {
            result.append(RememberedDisk(id: volume.id, name: volume.name))
        }
        while result.count > limit,
              let oldestAbsent = result.firstIndex(where: { disk in !mounted.contains { $0.id == disk.id } }) {
            result.remove(at: oldestAbsent)
        }
        return result
    }
}
