import AppKit

/// Checks GitHub for a newer Berth and, when asked, installs it in place of this copy and reopens.
/// Only on request: nothing is sent until the person checks, and then only GitHub's usual request details.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    enum Status: Equatable { case idle, checking, upToDate, available(String), installing, failed(String) }
    @Published private(set) var status = Status.idle
    private(set) var release: Release.Info?
    private let session = URLSession(configuration: .ephemeral)

    static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    private struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    func check() async {
        guard status != .checking, status != .installing else { return }
        status = .checking
        do {
            var request = URLRequest(url: Release.latest)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem("GitHub didn't answer. Try again later.") }
            let info = try JSONDecoder().decode(Release.Info.self, from: data)
            guard info.draft != true, info.prerelease != true, info.zip != nil, Release.isNewer(info.version, than: Self.current) else {
                release = nil
                status = .upToDate
                return
            }
            release = info
            status = .available(info.version)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    /// Downloads the release, checks it is an intact Berth of that version, swaps it in for this copy and reopens it.
    func install() async {
        guard let release, let zip = release.zip, status != .installing else { return }
        let app = Bundle.main.bundleURL
        let files = FileManager.default
        // A copy opened straight from Downloads runs from a read-only spot macOS picks; it can't be replaced there.
        guard !app.path.contains("/AppTranslocation/"), files.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            status = .failed("Berth can't replace itself where it is. Move it to your Applications folder, open it from there and try again.")
            return
        }
        status = .installing
        let work = files.temporaryDirectory.appending(path: "Berth-update-\(UUID().uuidString)")
        defer { try? files.removeItem(at: work) }
        do {
            guard zip.size < 200_000_000 else { throw Problem("The download is larger than expected.") }
            try files.createDirectory(at: work, withIntermediateDirectories: true)
            let (download, response) = try await session.download(from: zip.browser_download_url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem("The download didn't finish. Try again later.") }
            let archive = work.appending(path: "Berth.zip")
            try files.moveItem(at: download, to: archive)
            try await Self.run("/usr/bin/ditto", ["-x", "-k", archive.path, work.appending(path: "new").path])
            let new = work.appending(path: "new/Berth.app")
            guard let bundle = Bundle(url: new), bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
                  bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == release.version else {
                throw Problem("The download isn't Berth \(release.version).")
            }
            // A damaged or altered app fails this check, so it is never installed.
            do { try await Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", new.path]) } catch { throw Problem("The download failed its signature check, so it wasn't installed.") }
            _ = try files.replaceItemAt(app, withItemAt: new)
            try relaunch(app)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    /// Opens the new copy once this one has quit, so two never run at once.
    private func relaunch(_ app: URL) throws {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Paths and the process number are passed as arguments, never pasted into the script.
        helper.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$0\"",
                            app.path, String(ProcessInfo.processInfo.processIdentifier)]
        try helper.run()
        NSApp.terminate(nil)
    }

    private nonisolated static func run(_ tool: String, _ arguments: [String]) async throws {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw Problem("\(URL(fileURLWithPath: tool).lastPathComponent) failed.") }
        }.value
    }

    /// For the menu bar: checks, then says what it found and offers to install.
    func checkAndTell() async {
        await check()
        let alert = NSAlert()
        switch status {
        case .available(let version):
            alert.messageText = "Berth \(version) is available"
            alert.informativeText = "You have \(Self.current). Berth will download it, install it in place of this copy and reopen."
            alert.addButton(withTitle: "Install and Reopen")
            alert.addButton(withTitle: "Release Notes")
            alert.addButton(withTitle: "Later")
        case .upToDate:
            alert.messageText = "Berth is up to date"
            alert.informativeText = "\(Self.current) is the newest version."
        case .failed(let text):
            alert.messageText = "Couldn't check for updates"
            alert.informativeText = text
        default: return
        }
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn: if case .available = status { await install() }
        case .alertSecondButtonReturn: openNotes()
        default: break
        }
        if case .failed(let text) = status, alert.messageText.hasPrefix("Berth ") {
            let problem = NSAlert()
            problem.messageText = "Berth couldn't update"
            problem.informativeText = text
            problem.runModal()
        }
    }

    func openNotes() {
        if let url = release?.html_url, Release.isOwnPage(url) { NSWorkspace.shared.open(url) }
    }
}
