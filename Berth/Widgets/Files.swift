import AppKit
import Security
import SwiftUI

enum Places {
    static var applications: URL { FileManager.default.urls(for: .applicationDirectory, in: .localDomainMask).first ?? .applicationDirectory }

    static var support: URL {
        // Lets a test run use its own folder instead of the real settings.
        if let path = ProcessInfo.processInfo.environment["BERTH_HOME"] { return URL(filePath: path) }
        return URL.applicationSupportDirectory.appending(path: "Berth")
    }
}

enum Keychain {
    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "local.berth.app.stripe", kSecAttrAccount: account]
    }
    static func read(_ account: String) -> String? {
        var result: CFTypeRef?
        let request = query(account).merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func save(_ value: String, _ account: String) throws {
        delete(account)
        let status = SecItemAdd(query(account).merging([kSecValueData: Data(value.utf8)]) { $1 } as CFDictionary, nil)
        if status != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
    static func delete(_ account: String) { SecItemDelete(query(account) as CFDictionary) }
}

/// Custom icons, stored as PNGs. Items refer to them by file name.
@MainActor
enum Icons {
    static var folder: URL { Places.support.appending(path: "Icons") }
    private static let cache = NSCache<NSString, NSImage>()

    static func image(_ item: DockItem) -> NSImage {
        custom(item.icon) ?? item.url.map { file($0) } ?? NSImage()
    }
    static func file(_ url: URL) -> NSImage {
        let key = url.path as NSString
        if let image = cache.object(forKey: key) { return image }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        image.size = NSSize(width: 256, height: 256)
        cache.setObject(image, forKey: key)
        return image
    }
    static func custom(_ name: String) -> NSImage? {
        guard !name.isEmpty else { return nil }
        let url = folder.appending(path: URL(filePath: name).lastPathComponent)
        if let image = cache.object(forKey: url.path as NSString) { return image }
        guard let image = NSImage(contentsOf: url) else { return nil }
        cache.setObject(image, forKey: url.path as NSString)
        return image
    }
    static func all() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".png") }.sorted()
    }

    @discardableResult
    static func add(_ data: Data, name: String) throws -> String {
        guard data.count <= 10_000_000, let image = NSImage(data: data), image.isValid,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 512, pixelsHigh: 512, bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap)
        else { throw NSError(domain: "Berth", code: 1, userInfo: [NSLocalizedDescriptionKey: "That isn’t an image Berth can read, or it is larger than 10 MB."]) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let scale = min(512 / image.size.width, 512 / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: NSRect(x: (512 - size.width) / 2, y: (512 - size.height) / 2, width: size.width, height: size.height))
        NSGraphicsContext.restoreGraphicsState()
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = "\(name.filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(40))-\(UUID().uuidString.prefix(6)).png"
        try png.write(to: folder.appending(path: file), options: .atomic)
        return file
    }

    static func download(_ text: String) async throws -> String {
        guard let url = Link.url(text) else { throw URLError(.badURL) }
        // Ephemeral so nothing is cached on disk; an icon has no reason to be larger than a few megabytes.
        let (data, response) = try await URLSession(configuration: .ephemeral).data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        guard data.count <= 10_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
        return try add(data, name: url.host() ?? "icon")
    }
}

/// Files parked on a shelf. Copies live in Berth's own folder; references stay where they are.
@MainActor
enum Shelf {
    static var folder: URL { Places.support.appending(path: "Shelf") }

    static func add(_ files: [URL], to item: UUID, in dock: UUID) {
        guard let config = DockController.shared.dock(dock)?.items.first(where: { $0.id == item })?.widget else { return }
        var added: [URL] = []
        for file in files where !config.files.contains(file) {
            guard config.copyFiles else { added.append(file); continue }
            do {
                let place = folder.appending(path: UUID().uuidString)
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
                let copy = place.appending(path: file.lastPathComponent)
                try FileManager.default.copyItem(at: file, to: copy)
                added.append(copy)
            } catch { DockController.shared.report(error) }
        }
        DockController.shared.updateWidget(item, in: dock) { $0.files += added }
    }

    /// Only touches Berth's own copies, and puts those in the Trash.
    static func discard(_ files: [URL]) {
        // Whole folder names are compared, so a folder such as "Shelf2" never counts as inside "Shelf".
        let own = folder.standardizedFileURL.pathComponents
        for file in files where file.standardizedFileURL.pathComponents.count > own.count && file.standardizedFileURL.pathComponents.starts(with: own) {
            do {
                try FileManager.default.trashItem(at: file, resultingItemURL: nil)
                try FileManager.default.removeItem(at: file.deletingLastPathComponent())
            } catch { NSLog("Berth: could not discard shelf copy: \(error.localizedDescription)") }
        }
    }

    static func clearTemporary() {
        let controller = DockController.shared!
        for dock in controller.state.docks {
            for item in dock.items where item.widget?.type == .shelf && item.widget?.keepAfterQuit == false {
                discard(item.widget?.files ?? [])
                controller.updateWidget(item.id, in: dock.id) { $0.files = [] }
            }
        }
        // Copies cut off a shelf stay until now so they can still be pasted.
        let kept = Set(controller.state.docks.flatMap(\.items).flatMap { $0.widget?.files ?? [] }.map { $0.deletingLastPathComponent().standardizedFileURL })
        for place in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where !kept.contains(place.standardizedFileURL) {
            try? FileManager.default.trashItem(at: place, resultingItemURL: nil)
        }
    }

    /// Puts files on the clipboard, so Finder or any app can paste them.
    static func copy(_ files: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(files as [NSURL])
    }
}

enum TrashFiles {
    static var folder: URL { URL.homeDirectory.appending(path: ".Trash") }

    /// nil when macOS does not let Berth look (it needs Full Disk Access).
    static func list() -> [URL]? {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?
            .filter { $0.lastPathComponent != ".DS_Store" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    @MainActor static func trash(_ files: [URL]) {
        for file in files {
            do {
                var result: NSURL?
                try FileManager.default.trashItem(at: file, resultingItemURL: &result)
                if let path = result?.path { DockController.shared.state.trashOrigins[path] = file.path }
            } catch { DockController.shared.report(error) }
        }
        LiveState.shared.refresh()
    }

    @MainActor static func restore(_ file: URL) {
        guard let origin = DockController.shared.state.trashOrigins[file.path] else { return }
        do {
            // moveItem refuses to replace an existing file.
            try FileManager.default.moveItem(at: file, to: URL(filePath: origin))
            DockController.shared.state.trashOrigins[file.path] = nil
        } catch { DockController.shared.report(error) }
        LiveState.shared.refresh()
    }

    @MainActor static func delete(_ file: URL) {
        guard DockController.shared.confirm("Delete “\(file.lastPathComponent)” permanently?", "You can’t undo this.", "Delete") else { return }
        do {
            try FileManager.default.removeItem(at: file)
            DockController.shared.state.trashOrigins[file.path] = nil
        } catch { DockController.shared.report(error) }
        LiveState.shared.refresh()
    }

    @MainActor static func empty() {
        guard DockController.shared.confirm("Empty the Trash?", "Everything in it is deleted permanently. You can’t undo this.", "Empty Trash") else { return }
        var error: NSDictionary?
        NSAppleScript(source: "tell application \"Finder\" to empty trash")?.executeAndReturnError(&error)
        if let error {
            let reason = error[NSAppleScript.errorMessage] as? String ?? "Finder did not respond."
            DockController.shared.report(NSError(domain: "Berth", code: 2, userInfo: [NSLocalizedDescriptionKey: "The Trash was not emptied.", NSLocalizedRecoverySuggestionErrorKey: reason]))
        } else { DockController.shared.state.trashOrigins = [:] }
        LiveState.shared.refresh()
    }
}

struct FileTile: View {
    let url: URL
    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: Icons.file(url)).resizable().frame(width: 48, height: 48)
            Text(url.lastPathComponent).font(.caption).lineLimit(2).multilineTextAlignment(.center).frame(width: 84, height: 30, alignment: .top)
        }
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(object: url as NSURL) }
        .help(url.lastPathComponent)
    }
}

private let tiles = Array(repeating: GridItem(.fixed(88)), count: 4)

struct FolderPopup: View {
    let folders: [URL]
    @State private var selected = 0
    @State private var path: [URL] = []
    @State private var files: [URL] = []
    @State private var problem: String?

    private var current: URL? { path.last ?? (folders.indices.contains(selected) ? folders[selected] : nil) }

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                if !path.isEmpty { Button { path.removeLast() } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Back") }
                if folders.count > 1, path.isEmpty {
                    Picker("Folder", selection: $selected) { ForEach(folders.indices, id: \.self) { Text(folders[$0].lastPathComponent).tag($0) } }.labelsHidden()
                } else { Text(current?.lastPathComponent ?? "No folder").font(.headline) }
                Spacer()
                if let current { Button("Open in Finder") { Launcher.open(current); Popup.shared.close() } }
            }
            if let problem { Text(problem).foregroundStyle(.secondary) }
            else if files.isEmpty { Text("This folder is empty.").foregroundStyle(.secondary) }
            ScrollView {
                LazyVGrid(columns: tiles) {
                    ForEach(files, id: \.self) { file in
                        Button { open(file) } label: { FileTile(url: file) }.buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 300)
        }
        .frame(width: 400)
        .task(id: current) { load() }
    }

    private func open(_ file: URL) {
        if file.hasDirectoryPath, !NSWorkspace.shared.isFilePackage(atPath: file.path) { path.append(file) } else { Launcher.open(file); Popup.shared.close() }
    }
    private func load() {
        problem = nil
        files = []
        guard let current else { problem = "Choose a folder in Customize."; return }
        do {
            files = try FileManager.default.contentsOfDirectory(at: current, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        } catch { problem = error.localizedDescription }
    }
}

struct ShelfPopup: View {
    @ObservedObject var controller: DockController
    let itemID: UUID
    let dockID: UUID
    // Files moved away elsewhere (pasted with Option, dragged out and moved) drop off the list.
    private var files: [URL] { (controller.dock(dockID)?.items.first { $0.id == itemID }?.widget?.files ?? []).filter { FileManager.default.fileExists(atPath: $0.path) } }

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("Shelf").font(.headline)
                Spacer()
                Button("Copy All") { Shelf.copy(files) }.disabled(files.isEmpty)
                Button("Clear") { remove(files) }.disabled(files.isEmpty)
            }
            if files.isEmpty { Text("Drop files here or on the shelf icon.").foregroundStyle(.secondary) }
            ScrollView {
                LazyVGrid(columns: tiles) {
                    ForEach(files, id: \.self) { file in
                        Button { Launcher.open(file) } label: { FileTile(url: file) }.buttonStyle(.plain)
                            .contextMenu {
                                Button("Copy") { Shelf.copy([file]) }
                                Button("Cut") { Shelf.copy([file]); controller.updateWidget(itemID, in: dockID) { $0.files.removeAll { $0 == file } } }
                                Divider()
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                                Button("Remove from Shelf") { remove([file]) }
                            }
                    }
                }
            }
            .frame(height: 200)
        }
        .frame(width: 400)
        .onDrop(of: [.fileURL], isTargeted: nil) { Drop.load($0) { Shelf.add($0.filter(\.isFileURL), to: itemID, in: dockID) } }
    }

    private func remove(_ gone: [URL]) {
        Shelf.discard(gone)
        controller.updateWidget(itemID, in: dockID) { $0.files.removeAll(where: gone.contains) }
    }
}

struct TrashPopup: View {
    @ObservedObject var live = LiveState.shared
    @ObservedObject var controller: DockController

    var body: some View {
        let files = TrashFiles.list()
        VStack(alignment: .leading) {
            HStack {
                Text("Trash").font(.headline)
                Spacer()
                Button("Open in Finder") { Launcher.open(TrashFiles.folder); Popup.shared.close() }
                Button("Empty…") { Popup.shared.close(); TrashFiles.empty() }.disabled(files?.isEmpty == true)
            }
            if let files {
                if files.isEmpty { Text("The Trash is empty.").foregroundStyle(.secondary) }
                List(files, id: \.self) { file in
                    HStack {
                        Image(nsImage: Icons.file(file)).resizable().frame(width: 20, height: 20)
                        Text(file.lastPathComponent).lineLimit(1)
                        Spacer()
                        if controller.state.trashOrigins[file.path] != nil { Button("Put Back") { TrashFiles.restore(file) } }
                        Button { Popup.shared.close(); TrashFiles.delete(file) } label: { Image(systemName: "xmark.bin") }.accessibilityLabel("Delete \(file.lastPathComponent) permanently")
                    }
                }
                .frame(height: 260)
            } else {
                Text("To list and count files here, give Berth Full Disk Access.").foregroundStyle(.secondary)
                Button("Open Privacy Settings") { Permission.open("Privacy_AllFiles") }
            }
        }
        .frame(width: 400)
    }
}
