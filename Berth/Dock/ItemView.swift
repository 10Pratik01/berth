import AppKit
import SwiftUI

struct ItemView: View {
    @EnvironmentObject var controller: DockController
    let dock: Dock
    let item: DockItem

    var body: some View {
        content
            .contextMenu { ItemMenu(dock: dock, item: item) }
            .onDrag {
                controller.draggedItem = item.id
                let provider = NSItemProvider()
                // Visible only to Berth, so dropping an icon elsewhere never moves the real file.
                provider.registerDataRepresentation(forTypeIdentifier: "local.berth.item", visibility: .ownProcess) { $0(Data(), nil); return nil }
                return provider
            }
            .onDrop(of: acceptsFiles ? [.dockItem, .fileURL] : [.dockItem], delegate: ItemDrop(controller: controller, dock: dock, item: item))
    }

    private var acceptsFiles: Bool { [.trash, .shelf].contains(item.widget?.type) || isApp }
    private var isApp: Bool { item.url?.pathExtension == "app" }

    @ViewBuilder private var content: some View {
        if let widget = item.widget { WidgetView(dock: dock, item: item, config: widget) }
        else if let url = item.url { FileItemView(dock: dock, item: item, url: url) }
    }
}

struct ItemDrop: DropDelegate {
    let controller: DockController
    let dock: Dock
    let item: DockItem

    func dropEntered(info _: DropInfo) {
        guard let dragged = controller.draggedItem, dragged != item.id, dock.items.contains(where: { $0.id == dragged }) else { return }
        withAnimation(.snappy) { controller.update(dock.id) { $0.move(dragged, onto: item.id) } }
    }
    func dropUpdated(info _: DropInfo) -> DropProposal? { DropProposal(operation: controller.draggedItem == nil ? .copy : .move) }
    func performDrop(info: DropInfo) -> Bool {
        if let dragged = controller.draggedItem {
            controller.draggedItem = nil
            // Dropped on an item in another dock: move it across.
            if let source = controller.state.docks.first(where: { $0.items.contains { $0.id == dragged } }), source.id != dock.id,
               let moved = source.items.first(where: { $0.id == dragged }) {
                controller.update(source.id) { $0.items.removeAll { $0.id == dragged } }
                controller.update(dock.id) { $0.items.insert(moved, at: $0.items.firstIndex { $0.id == item.id } ?? $0.items.count) }
            }
            return true
        }
        return Drop.load(info.itemProviders(for: [.fileURL])) { receive($0.filter(\.isFileURL)) }
    }

    @MainActor private func receive(_ files: [URL]) {
        if item.widget?.type == .trash { TrashFiles.trash(files) }
        else if item.widget?.type == .shelf { Shelf.add(files, to: item.id, in: dock.id) }
        else if let app = item.url {
            NSWorkspace.shared.open(files, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        }
    }
}

struct ItemMenu: View {
    @EnvironmentObject var controller: DockController
    let dock: Dock
    let item: DockItem

    var body: some View {
        if let url = item.url {
            if let app = LiveState.shared.app(at: url) {
                Button(app.isHidden ? "Show" : "Hide") { if app.isHidden { app.unhide() } else { app.hide() } }
                Button("Quit \(item.title)") { app.terminate() }
            } else {
                Button("Open") { Launcher.open(url) }
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Divider()
        }
        if item.widget?.type == .trash {
            Button("Open Trash") { Launcher.open(TrashFiles.folder) }
            Button("Empty Trash…") { TrashFiles.empty() }
            Divider()
        }
        if let group = item.widget, group.type == .appGroup, !group.apps.isEmpty {
            Button("Open All") { AppGroupLauncher.open(group) }
            Button("Quit All") { AppGroupLauncher.quit(group) }
            Divider()
        }
        if item.widget?.type == .nowPlaying {
            Button("Play or Pause") { NowPlaying.shared.send(.playPause) }
            Button("Next Track") { NowPlaying.shared.send(.next) }
            Button("Previous Track") { NowPlaying.shared.send(.previous) }
            Divider()
        }
        if item.widget?.type == .pet {
            Button("Feed") { controller.updateWidget(item.id, in: dock.id) { $0.fedAt = Date() } }
            Button("Play") { controller.updateWidget(item.id, in: dock.id) { $0.playedAt = Date() } }
            Divider()
        }
        Button("Customize…") { Screens.item(item.id, in: dock.id) }
        Button("Duplicate") {
            var copy = item
            copy.id = UUID()
            copy.widget?.files = []
            controller.update(dock.id) { dock in dock.items.insert(copy, at: (dock.items.firstIndex { $0.id == item.id } ?? dock.items.count - 1) + 1) }
        }
        .disabled(item.widget == nil)
        Button(dock.isVertical ? "Move Up" : "Move Left") { controller.update(dock.id) { $0.move(item.id, by: -1) } }
        Button(dock.isVertical ? "Move Down" : "Move Right") { controller.update(dock.id) { $0.move(item.id, by: 1) } }
        Button("Remove from Dock") { controller.removeItem(item, from: dock.id) }
        Divider()
        Button(dock.autohide ? "Turn Hiding Off" : "Turn Hiding On") { controller.update(dock.id) { $0.autohide.toggle() } }
        Button("Dock Settings…") { Screens.manager(select: dock.id) }
    }
}

enum Launcher {
    @MainActor static func open(_ url: URL) {
        if url.isFileURL, !FileManager.default.fileExists(atPath: url.path) {
            let alert = NSAlert()
            alert.messageText = "“\(url.lastPathComponent)” can’t be found"
            alert.informativeText = "It may have been moved, deleted, or be on a drive that isn’t connected."
            NSApp.activate()
            alert.runModal()
        } else if !NSWorkspace.shared.open(url) { NSSound.beep() }
    }
}

/// One app icon with its running dot, badge and hover previews. Shared by dock items and the live widgets.
struct AppIcon: View {
    @EnvironmentObject var controller: DockController
    @EnvironmentObject var live: LiveState
    let dock: Dock
    let owner: UUID
    let url: URL
    let title: String
    let image: NSImage
    var tint: RGBA?
    var dimmed = false
    var showName = false
    let action: (Anchor.Box) -> Void
    @State private var anchor = Anchor.Box()
    @State private var hover: Task<Void, Never>?

    var body: some View {
        let running = live.running.contains { $0.url.path == url.standardizedFileURL.path }
        Button { hover?.cancel(); action(anchor) } label: {
            VStack(spacing: 2) {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .frame(width: dock.iconSize, height: dock.iconSize)
                    .overlay { if let color = tint ?? dock.tint { color.swiftUI.blendMode(.color).mask(Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)) } }
                    .compositingGroup()
                    .saturation(dimmed ? 0 : 1).opacity(dimmed ? 0.55 : 1)
                    .overlay(alignment: .topTrailing) { badge }
                if showName { Text(title).font(.caption2).lineLimit(1).frame(maxWidth: dock.iconSize + 16) }
                Circle().fill(.primary.opacity(running ? 0.7 : 0)).frame(width: 4, height: 4)
            }
            .contentShape(Rectangle())
        }
        .background(Anchor(box: anchor, dockID: dock.id))
        .onHover { inside in hoverChanged(inside, running: running) }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityValue([running ? "Running" : nil, badgeText.map { "\($0) notifications" }].compactMap { $0 }.joined(separator: ", "))
    }

    private var badgeText: String? {
        let settings = controller.state.settings
        guard settings.badges, let raw = live.badges[url.standardizedFileURL.path], !settings.badgeExcluded.contains(url.path) else { return nil }
        return Badge.text(raw, full: settings.fullBadgeCount)
    }

    @ViewBuilder private var badge: some View {
        if let badgeText {
            Text(badgeText).font(.system(size: max(9, dock.iconSize * 0.22), weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 4).frame(minWidth: max(14, dock.iconSize * 0.34), minHeight: max(14, dock.iconSize * 0.34))
                .background(.red, in: Capsule()).offset(x: 4, y: -4)
        }
    }

    private func hoverChanged(_ inside: Bool, running: Bool) {
        hover?.cancel()
        let settings = controller.state.settings
        guard inside, running, settings.previews, !settings.previewExcluded.contains(url.path), let app = live.app(at: url) else { return }
        hover = Task {
            try? await Task.sleep(for: .seconds(settings.previewDelay))
            guard !Task.isCancelled else { return }
            let windows = await AppWindows.list(pid: app.processIdentifier, settings: settings)
            guard !Task.isCancelled, !windows.isEmpty, controller.draggedItem == nil else { return }
            Popup.shared.show(owner, dock: dock.id, at: anchor.frame, hoverDelay: settings.previewHideDelay,
                              content: PreviewGrid(name: title, windows: windows, settings: settings))
        }
    }
}

struct FileItemView: View {
    @EnvironmentObject var controller: DockController
    let dock: Dock
    let item: DockItem
    let url: URL

    var body: some View {
        AppIcon(dock: dock, owner: item.id, url: url, title: item.title, image: Icons.image(item), tint: item.tint, showName: item.showName) { anchor in
            if let app = LiveState.shared.app(at: url) {
                Popup.shared.close()
                AppWindows.click(app, action: controller.state.settings.click)
            } else if item.folderView == .stack, url.hasDirectoryPath, url.pathExtension != "app" {
                Popup.shared.toggle(item.id, dock: dock.id, at: anchor.frame, content: FolderPopup(folders: [url]))
            } else {
                Launcher.open(url)
            }
        }
    }
}

struct PreviewGrid: View {
    let name: String
    @State var windows: [WindowInfo]
    let settings: AppSettings

    var body: some View {
        let compact = settings.forceCompact || windows.count > Int(settings.compactThreshold)
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.headline)
            if compact {
                ForEach(windows) { row($0).frame(width: 280) }
            } else {
                let columns = min(windows.count, max(1, Int(settings.previewColumns)))
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(settings.previewWidth)), count: max(columns, 1))) { ForEach(windows) { card($0) } }
            }
        }
        .buttonStyle(.plain)
    }

    private func card(_ window: WindowInfo) -> some View {
        VStack(spacing: 4) {
            Button { open(window) } label: {
                Group {
                    if let image = window.image { Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fit) }
                    else { Image(systemName: "macwindow").font(.largeTitle).foregroundStyle(.secondary) }
                }
                .frame(width: settings.previewWidth, height: settings.previewWidth * 0.625)
                .background(.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .accessibilityLabel(label(window))
            HStack { if settings.previewTitles { Text(label(window)).font(.caption).lineLimit(1) }; Spacer(minLength: 0); controls(window) }
        }
    }

    private func row(_ window: WindowInfo) -> some View {
        HStack { Button { open(window) } label: { Text(label(window)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }; controls(window) }
    }

    @ViewBuilder private func controls(_ window: WindowInfo) -> some View {
        if Permission.accessibility {
            control("xmark", "Close", window) { $0.press(kAXCloseButtonAttribute); windows.removeAll { $0.id == window.id } }
            control("minus", "Minimize", window) { $0.set(kAXMinimizedAttribute, kCFBooleanTrue) }
            control("arrow.up.left.and.arrow.down.right", "Zoom", window) { $0.press(kAXZoomButtonAttribute) }
        }
    }

    private func control(_ symbol: String, _ name: String, _ window: WindowInfo, _ action: @escaping (AX) -> Void) -> some View {
        Button { if let element = AppWindows.element(for: window) { action(element) } else { NSSound.beep() } } label: {
            Image(systemName: symbol).font(.caption2).frame(width: 16, height: 16).contentShape(Rectangle())
        }
        .help(name).accessibilityLabel("\(name) \(label(window))")
    }

    private func label(_ window: WindowInfo) -> String { window.title.isEmpty ? name : window.title }
    private func open(_ window: WindowInfo) { AppWindows.focus(window); Popup.shared.close() }
}
