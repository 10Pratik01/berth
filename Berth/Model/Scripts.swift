import Foundation

enum PlayerCommand: String {
    case playPause = "playpause"
    case next = "next track"
    case previous = "previous track"

    var mediaKey: Int32 {
        switch self {
        case .playPause: 16
        case .next: 17
        case .previous: 18
        }
    }

    /// The matching button in YouTube Music's player bar.
    var webButton: String {
        switch self {
        case .playPause: "#play-pause-button"
        case .next: ".next-button"
        case .previous: ".previous-button"
        }
    }
}

/// An AppleScript Berth may run. It can only be made by the builders below, from fixed text and an app on the
/// player or browser list, so nothing from a song title, a web page or anywhere else can become code.
struct ScriptSource: Hashable {
    let text: String
    private init(_ text: String) { self.text = text }

    static let players = ["com.apple.Music", "com.spotify.client"]
    static let browsers = ["com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "com.vivaldi.Vivaldi", "com.apple.Safari"]

    enum Fallback { case title, marker }
    static let noJavaScript = "nojs"
    static let nowPlaying = "return (player state as text) & linefeed & (name of current track) & linefeed & (artist of current track)"
    static let readJS = "(function(){var s=navigator.mediaSession;var m=s&&s.metadata;return [s?s.playbackState:'',m?m.title:'',m?m.artist:''].join(String.fromCharCode(10))})()"
    static func clickJS(_ command: PlayerCommand) -> String { "document.querySelector('ytmusic-player-bar \(command.webButton)').click()" }

    /// `body` must be one of the fixed commands above. Checked again inside, because "tell" opens an app that has quit.
    static func player(_ id: String, _ body: String) -> ScriptSource? {
        guard players.contains(id), body == nowPlaying || PlayerCommand(rawValue: body) != nil else { return nil }
        return ScriptSource("if application id \"\(id)\" is running then tell application id \"\(id)\" to \(body)")
    }

    /// Finds the first YouTube Music tab and runs `js` in it. Without permission for JavaScript, returns the tab's title or a marker.
    static func web(_ browser: String, js: String, fallback: Fallback) -> ScriptSource? {
        guard browsers.contains(browser), js == readJS || [PlayerCommand.playPause, .next, .previous].map(clickJS).contains(js) else { return nil }
        let safari = browser == "com.apple.Safari"
        let run = safari ? "do JavaScript \"\(js)\" in t" : "execute t javascript \"\(js)\""
        let title = safari ? "name of t" : "title of t"
        let otherwise = fallback == .title ? "\"title\" & linefeed & (\(title))" : "\"\(noJavaScript)\""
        return ScriptSource("""
        if application id "\(browser)" is running then
            tell application id "\(browser)"
                repeat with w in windows
                    repeat with t in tabs of w
                        if URL of t starts with "https://music.youtube.com" then
                            try
                                return "js" & linefeed & (\(run))
                            on error
                                return \(otherwise)
                            end try
                        end if
                    end repeat
                end repeat
            end tell
        end if
        return ""
        """)
    }
}
