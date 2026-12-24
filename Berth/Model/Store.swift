import Foundation

/// One JSON file plus a backup of the previous save. Unreadable files are set aside, never overwritten.
struct StateFile {
    enum Failure: Error { case newerVersion }
    let url: URL
    var backup: URL { url.appendingPathExtension("backup") }

    func load() throws -> SavedState {
        let files = FileManager.default
        for candidate in [url, backup] where files.fileExists(atPath: candidate.path) {
            do {
                return try read(candidate)
            } catch {
                NSLog("Berth: setting aside \(candidate.lastPathComponent): \(error)")
                let aside = candidate.appendingPathExtension("unreadable-\(UUID().uuidString)")
                try files.moveItem(at: candidate, to: aside)
            }
        }
        return SavedState()
    }

    func save(_ state: SavedState) throws {
        let files = FileManager.default
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if files.fileExists(atPath: url.path) {
            try Data(contentsOf: url).write(to: backup, options: .atomic)
        }
        try JSONEncoder().encode(state).write(to: url, options: .atomic)
    }

    private func read(_ file: URL) throws -> SavedState {
        guard var root = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        root = try fill(root, from: SavedState())
        guard let version = root["version"] as? Int, version <= SavedState.currentVersion else { throw Failure.newerVersion }
        // Before 1.4, keeping windows clear was one switch for every dock.
        let keptClear = (root["settings"] as? [String: Any])?["reserveSpace"] as? Bool == true
        root["settings"] = try fill(root["settings"], from: AppSettings())
        guard let docks = root["docks"] as? [[String: Any]] else { throw CocoaError(.fileReadCorruptFile) }
        root["docks"] = try docks.map { saved -> [String: Any] in
            var saved = saved
            if keptClear, saved["windowsOverlap"] == nil { saved["windowsOverlap"] = false }
            var dock = try fill(saved, from: Dock(name: ""))
            guard let items = dock["items"] as? [[String: Any]] else { throw CocoaError(.fileReadCorruptFile) }
            dock["items"] = try items.map { saved -> [String: Any] in
                var item = try fill(saved, from: DockItem())
                if let widget = item["widget"] { item["widget"] = try fill(widget, from: WidgetConfig(kind: "")) }
                return item
            }
            return dock
        }
        if let profiles = root["profiles"] as? [Any] { root["profiles"] = try profiles.map { try fill($0, from: Profile(name: "")) } }
        return try JSONDecoder().decode(SavedState.self, from: JSONSerialization.data(withJSONObject: root))
    }

    /// Adds defaults for settings that did not exist when the file was written.
    private func fill(_ saved: Any?, from defaults: some Encodable) throws -> [String: Any] {
        guard let saved = saved as? [String: Any],
              let base = try JSONSerialization.jsonObject(with: JSONEncoder().encode(defaults)) as? [String: Any]
        else { throw CocoaError(.fileReadCorruptFile) }
        return base.merging(saved) { $1 }
    }
}
