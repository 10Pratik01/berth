import AppKit

/// What Music or Spotify is playing. Both apps announce every change, so nothing is polled.
@MainActor
final class NowPlaying: ObservableObject {
    static let shared = NowPlaying()
    static let players = ["com.apple.Music", "com.spotify.client"]
    private static let notifications = ["com.apple.Music.playerInfo": "com.apple.Music", "com.spotify.client.PlaybackStateChanged": "com.spotify.client"]

    @Published private(set) var track: Track?
    private var observers: [NSObjectProtocol] = []
    private var quitObserver: NSObjectProtocol?

    func watch(_ needed: Bool) {
        guard needed == observers.isEmpty else { return }
        let center = DistributedNotificationCenter.default()
        guard needed else {
            observers.forEach(center.removeObserver)
            observers = []
            quitObserver.map(NSWorkspace.shared.notificationCenter.removeObserver)
            quitObserver = nil
            track = nil
            return
        }
        quitObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { if NowPlaying.shared.track?.player == id { NowPlaying.shared.track = nil } }
        }
        for (name, player) in Self.notifications {
            observers.append(center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { note in
                let info = note.userInfo ?? [:]
                MainActor.assumeIsolated { NowPlaying.shared.received(player, info) }
            })
        }
        ask()
    }

    private func received(_ player: String, _ info: [AnyHashable: Any]) {
        // Never ask a player anything here: one that is quitting announces "stopped", and asking would open it again.
        if let new = Track(player: player, info: info) { track = new }
        else if track?.player == player { track = nil }
    }

    /// Music that started before Berth has sent no announcement yet, so ask the players that are open.
    private func ask() {
        for id in Self.players where NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { !$0.isTerminated }) {
            // Checked again inside the script, because "tell" opens an app that has quit in the meantime.
            Script.run("if application id \"\(id)\" is running then tell application id \"\(id)\" to return (player state as text) & linefeed & (name of current track) & linefeed & (artist of current track)") { output in
                guard let found = output.flatMap({ Track(player: id, script: $0) }) else { return }
                if NowPlaying.shared.track == nil || found.playing { NowPlaying.shared.track = found }
            }
        }
    }

    /// `playpause`, `next track` or `previous track`.
    /// Only to a player that is open, so a control never starts one.
    func send(_ command: String) {
        guard let id = track?.player else { return }
        Script.run("if application id \"\(id)\" is running then tell application id \"\(id)\" to \(command)") { _ in }
    }
}

enum Script {
    /// Runs AppleScript in its own process, so an app that is slow to answer can't freeze Berth.
    static func run(_ source: String, done: @escaping @MainActor (String?) -> Void) {
        Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/osascript")
            process.arguments = ["-e", source]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            var output: String?
            if (try? process.run()) != nil {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                if process.terminationStatus == 0 { output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines) }
            }
            await MainActor.run { [output] in done(output) }
        }
    }
}
