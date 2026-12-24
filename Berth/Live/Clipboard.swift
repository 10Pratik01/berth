import AppKit

/// Recent clipboard contents, newest first. Kept in memory only, so it is gone when Berth quits.
@MainActor
final class Clipboard: ObservableObject {
    static let shared = Clipboard()
    @Published private(set) var clips: [Clip] = []
    private var limit = 20
    private var timer: Timer?
    private var seen = NSPasteboard.general.changeCount
    private var shots: NSMetadataQuery?
    private var shotsObserver: Any?
    /// Images copied without a file (Control-screenshots) are saved here so they can be dragged.
    private static let images = FileManager.default.temporaryDirectory.appending(path: "Berth Clips")

    /// macOS has no notice for clipboard changes, so the change counter is read once a second; that read is very cheap.
    func watch(_ needed: Bool, limit: Int, screenshots: Bool) {
        self.limit = limit
        watchScreenshots(needed && screenshots)
        if clips.count > limit { clips = Array(clips.prefix(limit)) }
        guard needed != (timer != nil) else { return }
        guard needed else { timer?.invalidate(); timer = nil; clips = []; try? FileManager.default.removeItem(at: Self.images); return }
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
        var clip = files.isEmpty ? Clip(text: board.string(forType: .string)) : Clip(files: files)
        if clip.text == nil, files.isEmpty, let image = Self.saveImage(board) { clip = Clip(files: [image]) }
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

    /// Spotlight marks every screenshot macOS saves; the query looks only in the folder they are saved to.
    private func watchScreenshots(_ on: Bool) {
        guard on != (shots != nil) else { return }
        shots?.stop()
        shots = nil
        if let shotsObserver { NotificationCenter.default.removeObserver(shotsObserver) }
        shotsObserver = nil
        guard on else { return }
        let query = NSMetadataQuery()
        query.predicate = NSPredicate(format: "kMDItemIsScreenCapture == 1 AND kMDItemContentCreationDate >= %@", Date() as NSDate)
        query.searchScopes = [Self.screenshotFolder]
        shotsObserver = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidUpdate, object: query, queue: .main) { note in
            let added = (note.userInfo?[NSMetadataQueryUpdateAddedItemsKey] as? [NSMetadataItem]) ?? []
            let urls = added.compactMap { ($0.value(forAttribute: NSMetadataItemPathKey) as? String).map { URL(filePath: $0) } }
            MainActor.assumeIsolated { for url in urls { Clipboard.shared.copy(Clip(files: [url])) } }
        }
        shots = query
        // Spotlight leaves out folders such as the Desktop until Berth may read them. Reading it once lets macOS ask,
        // and that read waits for the answer, so it happens off the main thread and the query starts after it.
        let folder = Self.screenshotFolder.path
        Task.detached(priority: .utility) {
            _ = try? FileManager.default.contentsOfDirectory(atPath: folder)
            await MainActor.run { _ = Clipboard.shared.shots?.start() }
        }
    }

    /// Where macOS saves screenshots: the Screenshot app's choice, or the Desktop.
    private static var screenshotFolder: URL {
        let chosen = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location").map { URL(filePath: ($0 as NSString).expandingTildeInPath) }
        return chosen ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }

    private static func saveImage(_ board: NSPasteboard) -> URL? {
        guard let image = NSImage(pasteboard: board), let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return nil }
        let url = images.appending(path: "Clipboard \(Date().formatted(.iso8601.time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: ".")).png")
        do {
            try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
            try png.write(to: url)
            return url
        } catch { return nil }
    }

    func remove(_ clip: Clip) { clips.removeAll { $0 == clip } }
    func clear() { clips = [] }
}

