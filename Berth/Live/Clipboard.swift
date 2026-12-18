import AppKit

/// Recent clipboard contents, newest first. Kept in memory only, so it is gone when Berth quits.
@MainActor
final class Clipboard: ObservableObject {
    static let shared = Clipboard()
    @Published private(set) var clips: [Clip] = []
    private var limit = 20
    private var timer: Timer?
    private var seen = NSPasteboard.general.changeCount

    /// macOS has no notice for clipboard changes, so the change counter is read once a second; that read is very cheap.
    func watch(_ needed: Bool, limit: Int) {
        self.limit = limit
        if clips.count > limit { clips = Array(clips.prefix(limit)) }
        guard needed != (timer != nil) else { return }
        guard needed else { timer?.invalidate(); timer = nil; clips = []; return }
        seen = NSPasteboard.general.changeCount
        timer = .scheduledTimer(withTimeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { Clipboard.shared.check() } }
        timer?.tolerance = 0.5
    }

    private func check() {
        let board = NSPasteboard.general
        guard board.changeCount != seen else { return }
        seen = board.changeCount
        guard ClipHistory.shouldKeep(types: board.types?.map(\.rawValue) ?? []) else { return }
        let files = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        let clip = files.isEmpty ? Clip(text: board.string(forType: .string)) : Clip(files: files)
        let next = ClipHistory.adding(clip, to: clips, limit: limit)
        if next != clips { clips = next }
    }

    func copy(_ clip: Clip) {
        let board = NSPasteboard.general
        board.clearContents()
        if let text = clip.text { board.setString(text, forType: .string) } else { board.writeObjects(clip.files as [NSURL]) }
        seen = board.changeCount
        clips = ClipHistory.adding(clip, to: clips, limit: limit)
    }

    func remove(_ clip: Clip) { clips.removeAll { $0 == clip } }
    func clear() { clips = [] }
}
