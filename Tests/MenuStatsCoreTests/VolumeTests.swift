import XCTest
@testable import MenuStatsCore

final class VolumeTests: XCTestCase {
    private func mount(
        _ path: String, device: String = "/dev/disk9s1", id: UInt64 = 9, local: Bool = true,
        browsable: Bool = true, available: UInt64 = 50, total: UInt64 = 100
    ) -> MountEntry {
        MountEntry(
            path: path, device: device, fileSystemID: id, isLocal: local, isBrowsable: browsable,
            availableBlocks: available, totalBlocks: total, blockSize: 4_096
        )
    }

    private func external(
        _ uuid: String?, name: String? = nil, isInternal: Bool? = false, removable: Bool = false,
        virtual: Bool = false, backup: Bool = false
    ) -> DiskProperties {
        DiskProperties(
            uuid: uuid, name: name, isInternal: isInternal, isRemovable: removable,
            isVirtual: virtual, isBackup: backup
        )
    }

    private func volumes(
        _ mounts: [MountEntry], _ properties: [String: DiskProperties],
        current: ((MountEntry) -> Result<MountEntry, MetricCalculations.CurrentMountError>)? = nil
    ) -> [VolumeReading] {
        MetricCalculations.volumes(
            mounts: mounts,
            properties: { properties[$0.path] },
            current: current ?? { .success($0) }
        )
    }

    // MARK: Which disks are listed

    func testListsExternalAndRemovableDisksByDevicePropertiesNotByPath() {
        let listed = volumes([
            mount("/"),
            mount("/System/Volumes/Data", browsable: false),
            mount("/Volumes/Media", id: 1),
            mount("/Volumes/Second Internal", id: 2),
            mount("/Volumes/Writable Image", id: 3),
            mount("/Volumes/Server", id: 4, local: false),
            mount("/Volumes/Time Machine", id: 5),
            mount("/Volumes/Unknown Device", id: 6),
            mount("/Users/me/Mounts/Card", id: 7),
            mount("/Volumes/Mac Storage", id: 8)
        ], [
            "/": external("root"),
            "/System/Volumes/Data": external("data"),
            "/Volumes/Media": external("U-MEDIA", name: "Media"),
            "/Volumes/Second Internal": external("U-INT", isInternal: true),
            "/Volumes/Writable Image": external("U-IMG", isInternal: nil, removable: true, virtual: true),
            "/Volumes/Server": external("U-NET"),
            "/Volumes/Time Machine": external("U-TM", backup: true),
            "/Users/me/Mounts/Card": external("U-CARD", name: "Card", isInternal: true, removable: true),
            "/Volumes/Mac Storage": external("U-SSD", name: "Mac Storage")
        ])
        XCTAssertEqual(listed.map(\.name), ["Card", "Mac Storage", "Media"])
        XCTAssertEqual(listed.map(\.id), ["U-CARD", "U-SSD", "U-MEDIA"])
    }

    func testReadOnlyExternalDiskStaysListed() {
        // Mount flags such as read-only play no part, so a read-only remount
        // of a known disk is still connected.
        let listed = volumes([mount("/Volumes/Media")], ["/Volumes/Media": external("U-MEDIA")])
        XCTAssertEqual(listed.map(\.id), ["U-MEDIA"])
    }

    func testTimeMachineDisksAreRecognisedOnAPFSAndOnOlderDisks() {
        let apfs = MetricCalculations.diskProperties(
            uuid: "A", description: [:], apfsRoles: ["Backup"], hasBackupDatabase: false
        )
        let older = MetricCalculations.diskProperties(
            uuid: "B", description: [:], apfsRoles: nil, hasBackupDatabase: true
        )
        let plain = MetricCalculations.diskProperties(
            uuid: "C", description: [:], apfsRoles: ["Data"], hasBackupDatabase: false
        )
        XCTAssertTrue(apfs.isBackup)
        XCTAssertTrue(older.isBackup)
        XCTAssertFalse(plain.isBackup)
    }

    func testDiskPropertiesReadDeviceDescription() {
        let usb = MetricCalculations.diskProperties(
            uuid: "A",
            description: [
                "DAVolumeName": "Media", "DADeviceInternal": false, "DADeviceProtocol": "USB",
                "DAMediaRemovable": false, "DAMediaEjectable": false
            ],
            apfsRoles: nil, hasBackupDatabase: false
        )
        XCTAssertEqual(usb, external("A", name: "Media"))
        let image = MetricCalculations.diskProperties(
            uuid: "B",
            description: ["DADeviceProtocol": "Virtual Interface", "DAMediaEjectable": true],
            apfsRoles: nil, hasBackupDatabase: false
        )
        XCTAssertEqual(image, external("B", isInternal: nil, removable: true, virtual: true))
    }

    // MARK: Identity and capacity

    func testCapacityComesFromTheFreshReadNotTheMountTable() {
        let stale = mount("/Volumes/Media", available: 90)
        let listed = volumes([stale], ["/Volumes/Media": external("U")], current: { _ in
            .success(self.mount("/Volumes/Media", available: 10))
        })
        XCTAssertEqual(listed.first?.capacity?.freeBytes, 10 * 4_096)
    }

    func testEjectedDiskIsDroppedWhenItsPathNowBelongsToAnotherFilesystem() {
        // After an eject the leftover folder answers with another filesystem.
        // Each identity field is enough on its own.
        let enumerated = mount("/Volumes/Media", device: "/dev/disk7s1", id: 1)
        let answers = [
            mount("/Volumes/Media", device: "/dev/disk7s1", id: 3, available: 5),
            mount("/Volumes/Media", device: "/dev/disk3s5", id: 1, available: 5)
        ]
        for answer in answers {
            let listed = volumes([enumerated], ["/Volumes/Media": external("U")], current: { _ in .success(answer) })
            XCTAssertEqual(listed, [], "\(answer.device) \(answer.fileSystemID)")
        }
        let same = volumes([enumerated], ["/Volumes/Media": external("U")], current: { _ in .success(enumerated) })
        XCTAssertEqual(same.map(\.id), ["U"])
    }

    func testDevicePropertiesAreReadOnEveryPollAndOnlyForCandidateMounts() {
        var asked: [String] = []
        var name = "Media"
        let read = {
            MetricCalculations.volumes(
                mounts: [self.mount("/"), self.mount("/System/Volumes/Data", browsable: false),
                         self.mount("/Volumes/Server", local: false), self.mount("/Volumes/Media")],
                properties: { asked.append($0.path); return self.external("U", name: name) },
                current: { .success($0) }
            )
        }
        XCTAssertEqual(read().map(\.name), ["Media"])
        // Renamed while mounted: the next poll shows the new name.
        name = "Films"
        XCTAssertEqual(read().map(\.name), ["Films"])
        XCTAssertEqual(asked, ["/Volumes/Media", "/Volumes/Media"])
    }

    func testUnreadableDiskStaysListedWithoutNumbers() {
        let listed = volumes([mount("/Volumes/Media")], ["/Volumes/Media": external("U")], current: { _ in
            .failure(.unreadable)
        })
        XCTAssertEqual(listed.map(\.id), ["U"])
        XCTAssertNil(listed[0].capacity)
    }

    func testInvalidCapacityStaysListedWithoutNumbers() {
        let listed = volumes([mount("/Volumes/Empty", available: 0, total: 0)], ["/Volumes/Empty": external("U")])
        XCTAssertEqual(listed.map(\.id), ["U"])
        XCTAssertNil(listed[0].capacity)
    }

    func testSameNamedDisksKeepTheirOwnIdentityAndVolumeName() {
        // The second "Media" mounts at "/Volumes/Media 1" but is still named Media.
        let listed = volumes(
            [mount("/Volumes/Media", id: 1), mount("/Volumes/Media 1", device: "/dev/disk8s1", id: 2)],
            ["/Volumes/Media": external("U-A", name: "Media"), "/Volumes/Media 1": external("U-B", name: "Media")]
        )
        XCTAssertEqual(listed.map(\.name), ["Media", "Media"])
        XCTAssertEqual(listed.map(\.id), ["U-A", "U-B"])

        // Later only the second disk is connected, now at "/Volumes/Media".
        let alone = volumes([mount("/Volumes/Media", device: "/dev/disk8s1", id: 2)],
                            ["/Volumes/Media": external("U-B", name: "Media")])
        let rows = DiskRows.rows(mounted: alone, remembered: [
            RememberedDisk(id: "U-A", name: "Media"), RememberedDisk(id: "U-B", name: "Media")
        ])
        XCTAssertEqual(rows.map(\.id), ["U-B", "U-A"])
        XCTAssertEqual(rows.map(\.state), [.connected(alone[0].capacity), .notConnected])
    }

    func testDisksWithoutUUIDGetDistinctIDs() {
        let listed = volumes(
            [mount("/Volumes/A", device: "/dev/disk5s1", id: 1), mount("/Volumes/B", device: "/dev/disk6s1", id: 2)],
            ["/Volumes/A": external(nil, name: "CARD"), "/Volumes/B": external(nil, name: "CARD")]
        )
        XCTAssertEqual(Set(listed.map(\.id)).count, 2)
    }

    // MARK: Rows

    func testRowsShowConnectedDisksThenRememberedDisksThatAreAbsent() {
        let capacity = MetricCalculations.disk(availableBlocks: 1, totalBlocks: 2, blockSize: 512, volumeName: "SSD")
        let rows = DiskRows.rows(
            mounted: [VolumeReading(id: "U-SSD", name: "SSD", capacity: capacity),
                      VolumeReading(id: "U-BAD", name: "Stuck", capacity: nil)],
            remembered: [RememberedDisk(id: "U-OLD", name: "Old"), RememberedDisk(id: "U-SSD", name: "SSD"),
                         RememberedDisk(id: "U-ARCHIVE", name: "Archive")]
        )
        XCTAssertEqual(rows, [
            DiskRow(id: "U-SSD", name: "SSD", state: .connected(capacity)),
            DiskRow(id: "U-BAD", name: "Stuck", state: .connected(nil)),
            DiskRow(id: "U-ARCHIVE", name: "Archive", state: .notConnected),
            DiskRow(id: "U-OLD", name: "Old", state: .notConnected)
        ])
    }

    func testReconnectedDiskIsNotCalledNotConnectedWhileAnotherDiskHangs() {
        // The mounted list is left over from before the hang, so a remembered
        // disk that is missing from it may be connected by now.
        let rows = DiskRows.rows(
            mounted: [VolumeReading(id: "U-SLOW", name: "Slow", capacity: nil)],
            remembered: [RememberedDisk(id: "U-SLOW", name: "Slow"), RememberedDisk(id: "U-BACK", name: "Back")],
            complete: false
        )
        XCTAssertEqual(rows.map(\.state), [.connected(nil), .checking])
    }

    func testProductionTimeLimitIsTwoSeconds() {
        XCTAssertEqual(VolumeSampler.defaultTimeout, 2)
    }

    func testNoDiskIsCalledNotConnectedWhileTheListIsUnknown() {
        XCTAssertEqual(DiskRows.rows(mounted: nil, remembered: [RememberedDisk(id: "U", name: "Media")]), [])
    }

    // MARK: Remembered disks

    private func temporaryDefaults() -> (UserDefaults, String) {
        let suite = "MenuStatsTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    private func reading(_ id: String, _ name: String? = nil) -> VolumeReading {
        VolumeReading(id: id, name: name ?? id, capacity: nil)
    }

    func testForgottenDiskStaysForgottenAfterRelaunch() {
        let (defaults, suite) = temporaryDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = RememberedDiskStore(defaults: defaults)
        XCTAssertTrue(store.remember([reading("U-A", "Media"), reading("U-B", "Archive")]))
        XCTAssertEqual(RememberedDiskStore(defaults: defaults).disks.map(\.id), ["U-A", "U-B"])

        XCTAssertTrue(store.forget(id: "U-A"))
        XCTAssertEqual(store.disks.map(\.id), ["U-B"])
        XCTAssertEqual(RememberedDiskStore(defaults: defaults).disks, [RememberedDisk(id: "U-B", name: "Archive")])
    }

    func testRememberingWritesOnlyWhenTheListChanges() {
        let (defaults, suite) = temporaryDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = RememberedDiskStore(defaults: defaults)
        let mounted = [reading("U-A"), reading("U-B")]
        XCTAssertTrue(store.remember(mounted))
        // Clear the saved value: an unchanged poll must not write it back.
        defaults.removeObject(forKey: "rememberedDisks")
        XCTAssertFalse(store.remember(mounted))
        XCTAssertNil(defaults.object(forKey: "rememberedDisks"))
        XCTAssertFalse(store.forget(id: "U-UNKNOWN"))
        XCTAssertNil(defaults.object(forKey: "rememberedDisks"))
    }

    func testMoreMountedDisksThanTheLimitDoNotChurn() {
        let mounted = (1...9).map { reading("U-\($0)") }
        let first = RememberedDiskStore.updated([], mounted: mounted, limit: 8)
        XCTAssertEqual(first.map(\.id), mounted.map(\.id))
        XCTAssertEqual(RememberedDiskStore.updated(first, mounted: mounted, limit: 8), first)
    }

    func testOverTheLimitTheOldestAbsentDisksDropFirst() {
        let remembered = (1...8).map { RememberedDisk(id: "U-\($0)", name: "Disk \($0)") }
        let updated = RememberedDiskStore.updated(
            remembered, mounted: [reading("U-1"), reading("U-NEW")], limit: 8
        )
        XCTAssertEqual(updated.map(\.id), ["U-1", "U-3", "U-4", "U-5", "U-6", "U-7", "U-8", "U-NEW"])
    }

    func testRenamedDiskKeepsItsEntryUnderTheNewName() {
        let updated = RememberedDiskStore.updated(
            [RememberedDisk(id: "U-A", name: "Media")], mounted: [reading("U-A", "Films")], limit: 8
        )
        XCTAssertEqual(updated, [RememberedDisk(id: "U-A", name: "Films")])
    }

    // MARK: Time limit

    func testSlowDiskTimesOutWithoutQueueingMoreReads() async {
        let gate = DispatchSemaphore(value: 0)
        let calls = Counter()
        let sampler = VolumeSampler(read: {
            calls.increment()
            gate.wait()
            return []
        })
        let started = Date()
        let first = await sampler.sample(timeout: 0.2)
        XCTAssertEqual(first, .timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)

        // The stuck read is still running: answer at once, start nothing new.
        let again = Date()
        let second = await sampler.sample(timeout: 5)
        XCTAssertEqual(second, .timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(again), 1)
        XCTAssertEqual(calls.value, 1)

        gate.signal()
        gate.signal()
        var recovered = VolumeSample.timedOut
        for _ in 0..<50 where recovered == .timedOut {
            try? await Task.sleep(for: .milliseconds(20))
            recovered = await sampler.sample(timeout: 1)
        }
        XCTAssertEqual(recovered, .volumes([]))
    }

    func testReadErrorIsReportedNotHidden() async {
        let sampler = VolumeSampler(read: { throw SampleError.invalidStatistics })
        let sample = await sampler.sample(timeout: 1)
        XCTAssertEqual(sample, .failed(SampleError.invalidStatistics.localizedDescription))
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
