import AppKit
import Combine

/// What Music, Spotify or YouTube Music in a browser is playing. Music and Spotify announce every change;
/// a browser is asked every few seconds, but only while it is playing sound.
@MainActor
final class NowPlaying: ObservableObject {
    static let shared = NowPlaying()
    static let players = ["com.apple.Music", "com.spotify.client"]
    private static let notifications = ["com.apple.Music.playerInfo": "com.apple.Music", "com.spotify.client.PlaybackStateChanged": "com.spotify.client"]

    @Published private(set) var track: Track?
    private var observers: [NSObjectProtocol] = []
    private var quitObserver: NSObjectProtocol?
    private var soundWatch: AnyCancellable?
    private var webTimer: Timer?
    static let browsers = ["com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "com.vivaldi.Vivaldi", "com.apple.Safari"]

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
        Script.run(Self.webScript(browser, js: Self.readJS, fallback: "\"title\" & linefeed & (TITLE)")) { output in
            let shared = NowPlaying.shared
            if let found = output.flatMap({ Track(browser: browser, output: $0, sound: sound) }) {
                // A song playing in Music or Spotify is not replaced by a paused tab.
                if let current = shared.track, Self.players.contains(current.player), current.playing, !found.playing { return }
                if found != shared.track { shared.track = found }
            } else if shared.track?.player == browser { shared.track = nil }
        }
    }

    private static let readJS = "(function(){var s=navigator.mediaSession;var m=s&&s.metadata;return [s?s.playbackState:'',m?m.title:'',m?m.artist:''].join(String.fromCharCode(10))})()"

    /// Finds the first YouTube Music tab and runs `js` in it; `fallback` is returned when the browser doesn't allow JavaScript.
    private static func webScript(_ browser: String, js: String, fallback: String) -> String {
        let safari = browser == "com.apple.Safari"
        let run = safari ? "do JavaScript \"\(js)\" in t" : "execute t javascript \"\(js)\""
        let title = safari ? "name of t" : "title of t"
        return """
        if application id "\(browser)" is running then
            tell application id "\(browser)"
                repeat with w in windows
                    repeat with t in tabs of w
                        if URL of t starts with "https://music.youtube.com" then
                            try
                                return "js" & linefeed & (\(run))
                            on error
                                return \(fallback.replacingOccurrences(of: "TITLE", with: title))
                            end try
                        end if
                    end repeat
                end repeat
            end tell
        end if
        return ""
        """
    }

    /// YouTube Music's own buttons when JavaScript is allowed, otherwise the keyboard's media keys.
    private func sendWeb(_ browser: String, _ command: String) {
        let (selector, key): (String, Int32) = switch command {
        case "next track": (".next-button", 17)
        case "previous track": (".previous-button", 18)
        default: ("#play-pause-button", 16)
        }
        let js = "document.querySelector('ytmusic-player-bar \(selector)').click()"
        Script.run(Self.webScript(browser, js: js, fallback: "\"nojs\"")) { output in
            if output == "nojs" { Self.mediaKey(key) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { MainActor.assumeIsolated { NowPlaying.shared.readWeb(browser, sound: true) } }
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
        guard Self.players.contains(id) else { return sendWeb(id, command) }
        Script.run("if application id \"\(id)\" is running then tell application id \"\(id)\" to \(command)") { _ in }
    }
}

enum Script {
    private static let queue = DispatchQueue(label: "Berth.scripts", qos: .utility)
    nonisolated(unsafe) private static var compiled: [String: NSAppleScript] = [:]

    /// Runs AppleScript inside Berth, one script at a time on its own thread, so a slow app can't freeze the docks.
    /// Starting osascript for each check cost about 60 ms of processor time; this costs well under 1 ms.
    static func run(_ source: String, done: @escaping @MainActor (String?) -> Void) {
        queue.async {
            let script = compiled[source] ?? NSAppleScript(source: source)
            compiled[source] = script
            var error: NSDictionary?
            let result = script?.executeAndReturnError(&error)
            let output = error == nil ? result?.stringValue : nil
            DispatchQueue.main.async { MainActor.assumeIsolated { done(output) } }
        }
    }
}
