import Darwin
import DiskArbitration
import Foundation
import IOKit

/// One entry of the kernel's mount table.
struct MountEntry: Sendable, Equatable {
    let path: String
    let device: String
    /// The kernel's identifier for this mounted filesystem.
    let fileSystemID: UInt64
    let isLocal: Bool
    let isBrowsable: Bool
    let availableBlocks: UInt64
    let totalBlocks: UInt64
    let blockSize: UInt64
}

/// What the system reports about the device behind a mount.
struct DiskProperties: Sendable, Equatable {
    let uuid: String?
    let name: String?
    /// Nil when the device does not say, as with disk images.
    let isInternal: Bool?
    let isRemovable: Bool
    /// A disk image or other device without hardware behind it.
    let isVirtual: Bool
    let isBackup: Bool
}

/// Reads other disks through the mount table, Disk Arbitration, and statfs.
/// These calls can wait on a slow disk, so `VolumeSampler` runs them away from
/// the other readings. An instance is used from one queue at a time.
final class VolumeReader {
    private let session = DASessionCreate(kCFAllocatorDefault)
    /// Device properties do not change while a filesystem stays mounted.
    private var properties: [UInt64: DiskProperties] = [:]

    func read() throws -> [VolumeReading] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count >= 0 else { throw SampleError.posix(errno) }
        // Leave room for disks that mount between the two calls.
        var buffer = Array(repeating: statfs(), count: Int(count) + 8)
        // MNT_NOWAIT lists the mounts without waiting on any disk. Its capacity
        // values can be stale, so listed disks are read again with statfs.
        let filled = getfsstat(&buffer, Int32(MemoryLayout.stride(ofValue: buffer[0]) * buffer.count), MNT_NOWAIT)
        guard filled >= 0 else { throw SampleError.posix(errno) }
        let mounts = buffer.prefix(Int(filled)).map(Self.entry)
        properties = properties.filter { cached in mounts.contains { $0.fileSystemID == cached.key } }
        return MetricCalculations.volumes(
            mounts: mounts,
            properties: { [self] mount in
                if let cached = properties[mount.fileSystemID] { return cached }
                let read = readProperties(mount)
                properties[mount.fileSystemID] = read
                return read
            },
            current: { mount in
                var info = statfs()
                guard mount.path.withCString({ statfs($0, &info) }) == 0 else { return .failure(.unreadable) }
                return .success(Self.entry(info))
            }
        )
    }

    private static func entry(_ info: statfs) -> MountEntry {
        MountEntry(
            path: string(info.f_mntonname),
            device: string(info.f_mntfromname),
            fileSystemID: UInt64(UInt32(bitPattern: info.f_fsid.val.0)) << 32
                | UInt64(UInt32(bitPattern: info.f_fsid.val.1)),
            isLocal: info.f_flags & UInt32(MNT_LOCAL) != 0,
            isBrowsable: info.f_flags & UInt32(MNT_DONTBROWSE) == 0,
            availableBlocks: info.f_bavail,
            totalBlocks: info.f_blocks,
            blockSize: UInt64(info.f_bsize)
        )
    }

    private static func string<T>(_ field: T) -> String {
        withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    private func readProperties(_ mount: MountEntry) -> DiskProperties? {
        guard let session, mount.device.hasPrefix("/dev/"),
              let disk = DADiskCreateFromBSDName(kCFAllocatorDefault, session, mount.device),
              let description = DADiskCopyDescription(disk) as? [String: Any] else { return nil }
        let uuid = description[kDADiskDescriptionVolumeUUIDKey as String]
            .map { CFUUIDCreateString(kCFAllocatorDefault, ($0 as! CFUUID)) as String }
        let hasBackupDatabase = access(mount.path + "/Backups.backupdb", F_OK) == 0
        return MetricCalculations.diskProperties(
            uuid: uuid,
            description: description,
            apfsRoles: Self.apfsRoles(device: mount.device),
            hasBackupDatabase: hasBackupDatabase
        )
    }

    /// Roles of an APFS volume, such as Backup for a Time Machine disk.
    private static func apfsRoles(device: String) -> [String]? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, String(device.dropFirst(5))) else {
            return nil
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, "Role" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String]
    }
}

public enum VolumeSample: Sendable, Equatable {
    case volumes([VolumeReading])
    case failed(String)
    /// A disk did not answer in time. The read may still be running.
    case timedOut
}

/// Reads other disks on its own queue with a time limit, so a slow or hung
/// disk never holds up CPU, memory, or network readings.
public final class VolumeSampler: @unchecked Sendable {
    private let queue = DispatchQueue(label: "nl.wamelink.MenuStats.volumes")
    private let lock = NSLock()
    private var busy = false
    private let read: () throws -> [VolumeReading]

    public convenience init() {
        let reader = VolumeReader()
        self.init(read: reader.read)
    }

    /// `read` only ever runs on this sampler's serial queue.
    init(read: @escaping () throws -> [VolumeReading]) {
        self.read = read
    }

    public func sample(timeout: TimeInterval = 2) async -> VolumeSample {
        // A read that is still stuck keeps its one thread. Never queue another behind it.
        let alreadyBusy = lock.withLock {
            let was = busy
            busy = true
            return was
        }
        if alreadyBusy { return .timedOut }
        return await withCheckedContinuation { continuation in
            let once = Once(continuation)
            queue.async { [self] in
                let result: VolumeSample
                do {
                    result = .volumes(try read())
                } catch {
                    result = .failed(error.localizedDescription)
                }
                lock.withLock { busy = false }
                once.resume(result)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { once.resume(.timedOut) }
        }
    }

    /// One blocking read for command line use.
    public static func readNow() throws -> [VolumeReading] {
        try VolumeReader().read()
    }
}

/// Resumes a continuation with whichever result arrives first.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<VolumeSample, Never>?

    init(_ continuation: CheckedContinuation<VolumeSample, Never>) {
        self.continuation = continuation
    }

    func resume(_ sample: VolumeSample) {
        let waiting = lock.withLock {
            let waiting = continuation
            continuation = nil
            return waiting
        }
        waiting?.resume(returning: sample)
    }
}
