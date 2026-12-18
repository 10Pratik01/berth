import AppKit
import Combine

/// What Music, Spotify or YouTube Music in a browser is playing. Music and Spotify announce every change;
/// a browser is asked every few seconds, but only while it is playing sound.
@MainActor
final class NowPlaying: ObservableObject {
    static let shared = NowPlaying()
    static let players = ScriptSource.players
    private static let notifications = ["com.apple.Music.playerInfo": "com.apple.Music", "com.spotify.client.PlaybackStateChanged": "com.spotify.client"]

    @Published private(set) var track: Track?
    private var observers: [NSObjectProtocol] = []
    private var quitObserver: NSObjectProtocol?
    private var soundWatch: AnyCancellable?
    private var webTimer: Timer?
    static let browsers = ScriptSource.browsers

    func watch(_ needed: Bool) {
        guard needed == observers.isEmpty else { return }
        let center = DistributedNotificationCenter.default()
        guard needed else {
            observers.forEach(center.removeObserver)
            observers = []
            quitObserver.map(NSWorkspace.shared.notificationCenter.removeObserver)
            quitObserver = nil
            soundWatch = nil
            webTimer?.invalidate()
            webTimer = nil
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
        soundWatch = AudioSources.shared.$apps.sink { apps in MainActor.assumeIsolated { NowPlaying.shared.soundChanged(apps) } }
        ask()
    }

    private func playingBrowser(_ apps: [NSRunningApplication]) -> String? {
        apps.compactMap(\.bundleIdentifier).first { Self.browsers.contains($0) }
    }

    private func soundChanged(_ apps: [NSRunningApplication]) {
        if let browser = playingBrowser(apps) {
            readWeb(browser, sound: true)
            guard webTimer == nil else { return }
            // Browsers don't announce a new song, so ask while one plays.
            webTimer = .scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
                MainActor.assumeIsolated { if let browser = NowPlaying.shared.playingBrowser(AudioSources.shared.apps) { NowPlaying.shared.readWeb(browser, sound: true) } }
            }
            webTimer?.tolerance = 1
        } else {
            webTimer?.invalidate()
            webTimer = nil
            // Once more, to show it paused, or to clear it if the tab was closed.
            if let track, !Self.players.contains(track.player) { readWeb(track.player, sound: false) }
        }
    }

    private func readWeb(_ browser: String, sound: Bool) {
        guard let script = ScriptSource.web(browser, js: ScriptSource.readJS, fallback: .title) else { return }
        Script.run(script) { output in NowPlaying.shared.found(output, in: browser, sound: sound) }
    }

    private func found(_ output: String?, in browser: String, sound: Bool) {
        if let found = output.flatMap({ Track(browser: browser, output: $0, sound: sound) }) {
            // A song playing in Music or Spotify is not replaced by a paused tab.
            if let current = track, Self.players.contains(current.player), current.playing, !found.playing { return }
            if found != track { track = found }
        } else if track?.player == browser { track = nil }
    }

    /// YouTube Music's own buttons when JavaScript is allowed, otherwise the keyboard's media keys.
    private func sendWeb(_ browser: String, _ command: PlayerCommand) {
        guard let script = ScriptSource.web(browser, js: ScriptSource.clickJS(command), fallback: .marker) else { return }
        Script.run(script) { output in NowPlaying.shared.sent(command, output: output, to: browser) }
    }

    private func sent(_ command: PlayerCommand, output: String?, to browser: String) {
        if output == ScriptSource.noJavaScript { Self.mediaKey(command.mediaKey) }
        // Read the tab again once the player has had a moment to change.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.8))
            readWeb(browser, sound: true)
        }
    }

    /// Needs Accessibility, like any app that presses keys.
    private static func mediaKey(_ key: Int32) {
        for down in [true, false] {
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00),
                                           timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: Int((key << 16) | ((down ? 0xA : 0xB) << 8)), data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    private func received(_ player: String, _ info: [AnyHashable: Any]) {
        // Never ask a player anything here: one that is quitting announces "stopped", and asking would open it again.
        if let new = Track(player: player, info: info) { track = new }
        else if track?.player == player { track = nil }
    }

    /// Music that started before Berth has sent no announcement yet, so ask the players that are open.
    private func ask() {
        for id in Self.players where NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { !$0.isTerminated }) {
            guard let script = ScriptSource.player(id, ScriptSource.nowPlaying) else { continue }
            Script.run(script) { output in
                guard let found = output.flatMap({ Track(player: id, script: $0) }) else { return }
                if NowPlaying.shared.track == nil || found.playing { NowPlaying.shared.track = found }
            }
        }
    }

    /// Only to a player that is open, so a control never starts one.
    func send(_ command: PlayerCommand) {
        guard let id = track?.player else { return }
        guard Self.players.contains(id) else { return sendWeb(id, command) }
        if let script = ScriptSource.player(id, command.rawValue) { Script.run(script) }
    }
}

enum Script {
    private static let queue = DispatchQueue(label: "Berth.scripts", qos: .utility)
    nonisolated(unsafe) private static var compiled: [ScriptSource: NSAppleScript] = [:]

    /// Runs AppleScript inside Berth, one script at a time on its own thread, so a slow app can't freeze the docks.
    /// Starting osascript for each check cost about 60 ms of processor time; this costs well under 1 ms.
    static func run(_ source: ScriptSource, done: (@MainActor (String?) -> Void)? = nil) {
        queue.async {
            let script = compiled[source] ?? NSAppleScript(source: source.text)
            compiled[source] = script
            var error: NSDictionary?
            let result = script?.executeAndReturnError(&error)
            let output = error == nil ? result?.stringValue : nil
            guard let done else { return }
            Task { @MainActor in done(output) }
        }
    }
}
