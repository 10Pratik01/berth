import AppKit
import IOKit.ps
import SwiftUI

/// Reads processor, memory, battery, network and disk figures, only while a stats widget can be seen.
@MainActor
final class SystemStats: ObservableObject {
    static let shared = SystemStats()

    struct Reading: Equatable {
        /// 0...1 for the ring.
        var value: Double
        var text: String
        var detail: String
    }

    @Published private(set) var readings: [Stat: Reading] = [:]
    private var watchers: [ObjectIdentifier: (stat: Stat, seconds: Double)] = [:]
    private var timer: Timer?
    private let host = mach_host_self()
    private var lastTicks: (busy: UInt64, total: UInt64)?
    private var lastBytes: [String: (in: UInt32, out: UInt32)] = [:]
    private var lastNetwork: Date?
    private var lastDisk: Date?

    func set(_ watcher: StatWatcherView, seen: Bool) {
        let id = ObjectIdentifier(watcher)
        if seen { watchers[id] = (watcher.stat, watcher.seconds) } else { watchers[id] = nil }
        let seconds = watchers.values.map(\.seconds).min()
        timer?.invalidate()
        timer = nil
        guard let seconds else { return }
        sample()
        timer = .scheduledTimer(withTimeInterval: max(seconds, 1), repeats: true) { _ in MainActor.assumeIsolated { SystemStats.shared.sample() } }
        timer?.tolerance = max(seconds, 1) * 0.2
    }

    private func sample() {
        var next = readings
        for stat in Set(watchers.values.map(\.stat)) {
            switch stat {
            case .processor: next[stat] = processor() ?? next[stat]
            case .memory: next[stat] = memory()
            case .battery: next[stat] = battery()
            case .network: next[stat] = network() ?? next[stat]
            case .disk:
                // Free space changes slowly and is the most expensive to read.
                if lastDisk.map({ Date().timeIntervalSince($0) > 30 }) ?? true { lastDisk = Date(); next[stat] = disk() }
            }
        }
        if next != readings { readings = next }
    }

    private func processor() -> Reading? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) } }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        let busy = UInt64(ticks.0) + UInt64(ticks.1) + UInt64(ticks.3)
        let total = busy + UInt64(ticks.2)
        defer { lastTicks = (busy, total) }
        guard let last = lastTicks, total > last.total else { return nil }
        let used = Stats.percent(Double(busy - last.busy), of: Double(total - last.total))
        return Reading(value: used, text: "\(Int((used * 100).rounded()))%", detail: "Processor \(Int((used * 100).rounded()))% busy")
    }

    private func memory() -> Reading? {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) } }
        guard result == KERN_SUCCESS else { return nil }
        // Activity Monitor's "Memory Used": app memory, wired and compressed.
        let pages = Double(info.internal_page_count) - Double(info.purgeable_count) + Double(info.wire_count) + Double(info.compressor_page_count)
        let used = pages * Double(vm_kernel_page_size)
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        let share = Stats.percent(used, of: total)
        let format = { (bytes: Double) in ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory) }
        return Reading(value: share, text: "\(Int((share * 100).rounded()))%", detail: "Memory: \(format(used)) of \(format(total)) used")
    }

    private func battery() -> Reading {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as Array
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = description[kIOPSCurrentCapacityKey] as? Double,
                  let max = description[kIOPSMaxCapacityKey] as? Double else { continue }
            let level = Stats.percent(current, of: max)
            let charging = description[kIOPSIsChargingKey] as? Bool == true
            let percent = "\(Int((level * 100).rounded()))%"
            return Reading(value: level, text: percent, detail: "Battery \(percent)" + (charging ? ", charging" : ""))
        }
        return Reading(value: 0, text: "—", detail: "This Mac has no battery")
    }

    private func network() -> Reading? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var now: [String: (in: UInt32, out: UInt32)] = [:]
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard entry.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), let data = entry.ifa_data?.assumingMemoryBound(to: if_data.self).pointee else { continue }
            let name = String(cString: entry.ifa_name)
            if name.hasPrefix("lo") { continue }
            now[name] = (data.ifi_ibytes, data.ifi_obytes)
        }
        let date = Date()
        defer { lastBytes = now; lastNetwork = date }
        guard let last = lastNetwork else { return nil }
        let seconds = max(date.timeIntervalSince(last), 0.5)
        var down: UInt64 = 0
        var up: UInt64 = 0
        for (name, bytes) in now {
            guard let before = lastBytes[name] else { continue }
            down += Stats.delta(bytes.in, since: before.in)
            up += Stats.delta(bytes.out, since: before.out)
        }
        let text = "↓ \(Stats.speed(Double(down) / seconds))\n↑ \(Stats.speed(Double(up) / seconds))"
        return Reading(value: 0, text: text, detail: "Network: " + text.replacingOccurrences(of: "\n", with: ", "))
    }

    private func disk() -> Reading? {
        guard let values = try? URL(filePath: NSOpenStepRootDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
              let free = values.volumeAvailableCapacityForImportantUsage, let total = values.volumeTotalCapacity else { return nil }
        // Whole gigabytes, counted the way Finder does.
        let text = "\(Int((Double(free) / 1_000_000_000).rounded())) GB"
        return Reading(value: Stats.percent(Double(total) - Double(free), of: Double(total)), text: text, detail: "\(text) free on the startup disk")
    }
}

/// Invisible view that tells the sampler when its widget can be seen.
final class StatWatcherView: VisibleOnlyView {
    var stat = Stat.processor
    var seconds = 2.0
    override func seenChanged() { MainActor.assumeIsolated { SystemStats.shared.set(self, seen: isSeen) } }
}

struct StatWatcher: NSViewRepresentable {
    let stat: Stat
    let seconds: Double
    func makeNSView(context _: Context) -> StatWatcherView { StatWatcherView(frame: .zero) }
    func updateNSView(_ view: StatWatcherView, context _: Context) {
        guard view.stat != stat || view.seconds != seconds else { return }
        view.stat = stat
        view.seconds = seconds
        if view.isSeen { MainActor.assumeIsolated { SystemStats.shared.set(view, seen: true) } }
    }
}
