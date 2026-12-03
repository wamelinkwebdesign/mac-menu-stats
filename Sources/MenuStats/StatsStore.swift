import Combine
import AppKit
import Foundation
import MenuStatsCore
import MenuStatsAppControl

private actor SamplingService {
    private var sampler = SystemSampler()

    func sample() -> SystemSnapshot {
        sampler.sample()
    }
}

private actor AppSamplingService {
    private var sampler = AppUsageSampler()

    func sample() -> AppUsageSnapshot { sampler.sample() }
    func reset() { sampler.reset() }
}

@MainActor
final class StatsStore: ObservableObject {
    @Published private(set) var snapshot: SystemSnapshot?
    @Published private(set) var cpuHistory = SampleHistory(capacity: StatsStore.historyLength)
    @Published private(set) var memoryHistory = SampleHistory(capacity: StatsStore.historyLength)
    /// Other disks. Nil until the first reading and when the list cannot be read.
    @Published private(set) var volumes: [VolumeReading]?
    @Published private(set) var volumeError: String?
    /// False while `volumes` is left over from a read that did not finish.
    @Published private(set) var volumesAreCurrent = true
    /// Disks seen before, so a disconnected one stays listed.
    @Published private(set) var rememberedDisks: [RememberedDisk]
    @Published private(set) var appUsage: AppUsageSnapshot?
    @Published private(set) var quitFeedback: String?
    @Published private(set) var panelIsVisible = false
    @Published var refreshInterval: Int {
        didSet {
            UserDefaults.standard.set(refreshInterval, forKey: "refreshInterval")
            // Keep each graph on one time scale.
            cpuHistory.removeAll()
            memoryHistory.removeAll()
            start()
            if panelIsVisible { startAppPolling() }
        }
    }

    static let historyLength = 60

    private let service = SamplingService()
    private let appService = AppSamplingService()
    private let volumeSampler = VolumeSampler()
    private let diskMemory = RememberedDiskStore()
    private var refreshingVolumes = false
    private let quitController = AppQuitController()
    private var pollingTask: Task<Void, Never>?
    private var appPollingTask: Task<Void, Never>?
    private var refreshing = false
    private var refreshingApps = false
    private var appGeneration = 0
    private let appIcons = NSCache<NSString, NSImage>()

    init() {
        let saved = UserDefaults.standard.integer(forKey: "refreshInterval")
        refreshInterval = [1, 2, 5].contains(saved) ? saved : 2
        rememberedDisks = diskMemory.disks
        appIcons.countLimit = 32
    }

    func start() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                Task { await self.refreshVolumes() }
                await self.refreshSystem()
                do {
                    try await Task.sleep(for: .seconds(self.refreshInterval))
                } catch {
                    return
                }
            }
        }
    }

    func stop() {
        pollingTask?.cancel()
        pollingTask = nil
        setPanelVisible(false)
    }

    func refresh() async {
        Task { await refreshVolumes() }
        await refreshSystem()
        await refreshAppUsage()
    }

    private func refreshSystem() async {
        guard !refreshing else { return }
        refreshing = true
        let sample = await service.sample()
        if !Task.isCancelled {
            snapshot = sample
            cpuHistory.append(sample.cpuPercent)
            memoryHistory.append(sample.memory?.percentUsed)
        }
        refreshing = false
    }

    /// Runs apart from the other readings and gives up after a time limit.
    private func refreshVolumes() async {
        guard !refreshingVolumes else { return }
        refreshingVolumes = true
        switch await volumeSampler.sample() {
        case .volumes(let read):
            volumes = read
            volumeError = nil
            volumesAreCurrent = true
            if diskMemory.remember(read) { rememberedDisks = diskMemory.disks }
        case .failed(let message):
            volumes = nil
            volumesAreCurrent = true
            volumeError = "Other disks: \(message)"
        case .timedOut:
            // Keep the rows, drop numbers that can no longer be trusted.
            volumes = volumes?.map { $0.withoutCapacity() }
            volumesAreCurrent = false
            volumeError = "Other disks: a disk is not responding."
        }
        refreshingVolumes = false
    }

    func forgetDisk(_ id: String) {
        if diskMemory.forget(id: id) { rememberedDisks = diskMemory.disks }
    }

    func setPanelVisible(_ visible: Bool) {
        guard panelIsVisible != visible else { return }
        panelIsVisible = visible
        appGeneration += 1
        appPollingTask?.cancel()
        appPollingTask = nil
        appUsage = nil
        if visible { startAppPolling() }
    }

    private func startAppPolling() {
        appPollingTask?.cancel()
        appGeneration += 1
        appUsage = nil
        appPollingTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            await self.appService.reset()
            var firstSample = true
            while !Task.isCancelled && self.panelIsVisible {
                await self.refreshAppUsage()
                do {
                    try await Task.sleep(for: .seconds(firstSample ? 1 : self.refreshInterval))
                } catch {
                    return
                }
                firstSample = false
            }
        }
    }

    private func refreshAppUsage() async {
        guard panelIsVisible, !refreshingApps, !Task.isCancelled else { return }
        refreshingApps = true
        let generation = appGeneration
        let sample = await appService.sample()
        if !Task.isCancelled && panelIsVisible && generation == appGeneration {
            appUsage = sample
        }
        refreshingApps = false
    }

    func icon(for app: AppUsageReading) -> NSImage? {
        guard let path = app.bundlePath else { return nil }
        if let cached = appIcons.object(forKey: path as NSString) { return cached }
        let icon = NSWorkspace.shared.icon(forFile: path)
        appIcons.setObject(icon, forKey: path as NSString)
        return icon
    }

    func quitTarget(for app: AppUsageReading) -> AppQuitTarget? {
        quitController.prepare(app)
    }

    func requestQuit(_ target: AppQuitTarget, mode: AppQuitMode) {
        switch quitController.requestQuit(target, mode: mode) {
        case .requested:
            quitFeedback = mode == .force
                ? "Force quit requested for \(target.name)."
                : "Asked \(target.name) to quit. It may ask you to save your work."
        case .partiallyRequested:
            quitFeedback = mode == .force
                ? "Force quit requested for some instances of \(target.name). Other instances could not be stopped; try Activity Monitor."
                : "Some instances of \(target.name) accepted the quit request. Others did not; try their own Quit command."
        case .noLongerRunning:
            quitFeedback = "The selected instance of \(target.name) is no longer running."
        case .failed:
            quitFeedback = mode == .force
                ? "Could not force quit \(target.name). Try Activity Monitor."
                : "Could not request that \(target.name) quit. Try its own Quit command."
        }
        Task { await refresh() }
    }
}

enum StatsFormat {
    static func percent(_ value: Double?) -> String {
        guard let value else { return "..." }
        return String(format: "%.0f%%", value)
    }

    static func bytes(_ value: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .decimal
        formatter.allowedUnits = [.useGB, .useTB]
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: Int64(clamping: value))
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .decimal
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: Int64(bytesPerSecond.rounded())) + "/s"
    }

    static func pressure(_ value: MemoryPressure) -> String {
        switch value {
        case .normal: return "normal"
        case .warning: return "elevated"
        case .critical: return "high"
        }
    }

    static func historySpan(samples: Int, interval: Int) -> String {
        let seconds = samples * interval
        return seconds < 120 ? "\(seconds) seconds" : "\(seconds / 60) minutes"
    }

    static func memoryBytes(_ value: UInt64) -> String {
        String(format: "%.1f GiB", Double(value) / 1_073_741_824)
    }

    static func appMemory(_ value: UInt64) -> String {
        if value >= 1_073_741_824 { return memoryBytes(value) }
        return String(format: "%.0f MiB", Double(value) / 1_048_576)
    }

    static func appCPU(_ value: Double?) -> String {
        guard let value else { return "..." }
        return String(format: "%.1f%%", value)
    }

    static func menuTitle(_ snapshot: SystemSnapshot?) -> String {
        let cpu = snapshot?.cpuPercent.map { String(format: "%3.0f%%", $0) } ?? "  ..."
        let memory = snapshot?.memory.map { String(format: "%3.0f%%", $0.percentUsed) } ?? "  ..."
        let disk = snapshot?.disk.map { reading in
            let gb = Double(reading.freeBytes) / 1_000_000_000
            if gb >= 1_000 { return String(format: "%.1f TB", gb / 1_000) }
            return gb < 100 ? String(format: "%.1f GB", gb) : String(format: "%.0f GB", gb)
        } ?? "..."
        return "CPU \(cpu)   RAM \(memory)   \(disk) free"
    }
}
