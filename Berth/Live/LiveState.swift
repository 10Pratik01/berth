import AppKit

struct LiveApp: Equatable, Identifiable {
    var url: URL
    var name: String
    var pid: pid_t?
    var dimmed = false
    var id: String { "\(url.path)#\(pid ?? 0)" }
}

/// Running apps, badges, the macOS Dock's contents and apps in the current Space.
@MainActor
final class LiveState: ObservableObject {
    static let shared = LiveState()
    @Published private(set) var running: [LiveApp] = []
    @Published private(set) var badges: [String: String] = [:]
    @Published private(set) var dockApps: [LiveApp] = []
    @Published private(set) var spaceApps: [LiveApp] = []
    @Published private(set) var trashCount: Int?
    private var busy = false
    private var again = false
    private var asleep = false
    private var timer: Timer?
    private var trashWatch: DispatchSourceFileSystemObject?

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.activeSpaceDidChangeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { LiveState.shared.refresh() } }
        }
        center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LiveState.shared.asleep = true; LiveState.shared.poll(false) }
        }
        center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LiveState.shared.asleep = false; LiveState.shared.refresh() }
        }
        refresh()
    }

    /// Only for things macOS sends no event about: badges, Dock contents, and windows opening or closing.
    private func poll(_ needed: Bool) {
        guard needed && !asleep else { timer?.invalidate(); timer = nil; return }
        guard timer == nil else { return }
        timer = .scheduledTimer(withTimeInterval: 4, repeats: true) { _ in MainActor.assumeIsolated { LiveState.shared.refresh() } }
        timer?.tolerance = 1
    }

    private func watchTrash(_ needed: Bool) {
        guard needed else { trashWatch?.cancel(); trashWatch = nil; return }
        guard trashWatch == nil else { return }
        let file = open(TrashFiles.folder.path, O_EVTONLY)
        guard file >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: file, eventMask: .write, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { LiveState.shared.refresh() } }
        source.setCancelHandler { close(file) }
        source.resume()
        trashWatch = source
    }

    func app(at url: URL) -> NSRunningApplication? {
        guard let pid = running.first(where: { $0.url.path == url.standardizedFileURL.path })?.pid else { return nil }
        return NSRunningApplication(processIdentifier: pid)
    }

    func refresh() {
        guard let state = DockController.shared?.state else { return }
        let apps: [LiveApp] = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap { app in
            app.bundleURL.map { LiveApp(url: $0.standardizedFileURL, name: app.localizedName ?? $0.lastPathComponent, pid: app.processIdentifier) }
        }
        if apps != running { running = apps }
        let widgets = state.docks.flatMap(\.items).compactMap(\.widget)
        let trusted = Permission.accessibility
        let wantsDock = trusted && (state.settings.badges || widgets.contains { $0.type == .liveDock })
        let wantsSpace = widgets.contains { $0.type == .spaceApps }
        let wantsTrash = widgets.contains { $0.type == .trash }
        NowPlaying.shared.watch(widgets.contains { $0.type == .nowPlaying })
        // Also how Now playing learns that a browser started playing, for YouTube Music.
        AudioSources.shared.watch(widgets.contains { $0.type == .nowPlaying || $0.type == .privacy })
        Camera.shared.watch(widgets.contains { $0.type == .privacy })
        let histories = widgets.filter { $0.type == .clipboard }
        Clipboard.shared.watch(!histories.isEmpty, limit: Int(histories.map(\.historySize).max() ?? 20), screenshots: histories.contains(where: \.screenshots))
        poll(wantsDock || wantsSpace)
        watchTrash(wantsTrash)
        guard wantsDock || wantsSpace || wantsTrash else { return }
        // An event during a read must not be lost, now that no timer is sure to follow.
        guard !busy else { again = true; return }
        busy = true
        Task.detached(priority: .utility) {
            let entries = wantsDock ? Self.readDock() : []
            let space = wantsSpace ? Self.appsInSpace(apps, trusted: trusted) : []
            let count = wantsTrash ? TrashFiles.list()?.count : nil
            await MainActor.run { LiveState.shared.finish(entries, space, count) }
        }
    }

    private func finish(_ entries: [(LiveApp, String?)], _ space: [LiveApp], _ count: Int?) {
        busy = false
        let found = Dictionary(entries.compactMap { entry in entry.1.map { (entry.0.url.path, $0) } }, uniquingKeysWith: { a, _ in a })
        let list = entries.map(\.0)
        if found != badges { badges = found }
        if list != dockApps { dockApps = list }
        if space != spaceApps { spaceApps = space }
        if count != trashCount { trashCount = count }
        if again { again = false; refresh() }
    }

    nonisolated private static func readDock() -> [(LiveApp, String?)] {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return [] }
        return AX.app(dock.processIdentifier).children().flatMap { $0.children() }.compactMap { item in
            guard (item.value(kAXSubroleAttribute) as String?) == "AXApplicationDockItem", let url: URL = item.value(kAXURLAttribute) else { return nil }
            let badge: String? = item.value("AXStatusLabel")
            return (LiveApp(url: url.standardizedFileURL, name: item.title), badge?.isEmpty == false ? badge : nil)
        }
    }

    nonisolated private static func appsInSpace(_ apps: [LiveApp], trusted: Bool) -> [LiveApp] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let visible = Set(list.filter { $0[kCGWindowLayer as String] as? Int == 0 }.compactMap { $0[kCGWindowOwnerPID as String] as? pid_t })
        return apps.compactMap { app in
            guard let pid = app.pid else { return nil }
            if visible.contains(pid) { return app }
            // macOS does not say which Space a minimised window belongs to, so these appear in every Space.
            guard trusted, AX.app(pid).windows.contains(where: \.minimized) else { return nil }
            var copy = app
            copy.dimmed = true
            return copy
        }
    }
}
