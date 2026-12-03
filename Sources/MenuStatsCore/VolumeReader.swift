import Darwin
import Foundation
import IOKit

/// One entry of the kernel's mount table.
struct MountEntry: Sendable, Equatable {
    let path: String
    let device: String
    let isLocal: Bool
    let isReadOnly: Bool
    let isBrowsable: Bool
    let availableBlocks: UInt64
    let totalBlocks: UInt64
    let blockSize: UInt64
}

/// Lists other mounted disks from the kernel's mount table.
enum VolumeReader {
    static func read() throws -> [VolumeReading] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count >= 0 else { throw SampleError.posix(errno) }
        // Leave room for disks that mount between the two calls.
        var buffer = Array(repeating: statfs(), count: Int(count) + 8)
        // MNT_NOWAIT lists the mounts without waiting on any disk. Its capacity
        // values can be stale, so listed disks are read again below.
        let filled = getfsstat(&buffer, Int32(MemoryLayout.stride(ofValue: buffer[0]) * buffer.count), MNT_NOWAIT)
        guard filled >= 0 else { throw SampleError.posix(errno) }
        let mounts = buffer.prefix(Int(filled)).map { info in
            MountEntry(
                path: string(info.f_mntonname),
                device: string(info.f_mntfromname),
                isLocal: info.f_flags & UInt32(MNT_LOCAL) != 0,
                isReadOnly: info.f_flags & UInt32(MNT_RDONLY) != 0,
                isBrowsable: info.f_flags & UInt32(MNT_DONTBROWSE) == 0,
                availableBlocks: info.f_bavail,
                totalBlocks: info.f_blocks,
                blockSize: UInt64(info.f_bsize)
            )
        }
        let listed = mounts.filter(MetricCalculations.isListedVolume).map(refreshed)
        return MetricCalculations.volumes(mounts: listed, isBackup: isBackupVolume)
    }

    /// Current capacity from statfs. A failed read leaves no capacity, never zero.
    private static func refreshed(_ mount: MountEntry) -> MountEntry {
        var info = statfs()
        let failed = mount.path.withCString { statfs($0, &info) } != 0
        return MountEntry(
            path: mount.path, device: mount.device, isLocal: mount.isLocal,
            isReadOnly: mount.isReadOnly, isBrowsable: mount.isBrowsable,
            availableBlocks: failed ? 0 : info.f_bavail,
            totalBlocks: failed ? 0 : info.f_blocks,
            blockSize: failed ? 0 : UInt64(info.f_bsize)
        )
    }

    private static func string<T>(_ field: T) -> String {
        withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// True for an APFS volume with the Backup role, such as a Time Machine disk.
    private static func isBackupVolume(device: String) -> Bool {
        guard device.hasPrefix("/dev/"),
              let matching = IOBSDNameMatching(kIOMainPortDefault, 0, String(device.dropFirst(5))) else {
            return false
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else { return false }
        defer { IOObjectRelease(service) }
        let roles = IORegistryEntryCreateCFProperty(service, "Role" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String]
        return roles?.contains("Backup") == true
    }
}
