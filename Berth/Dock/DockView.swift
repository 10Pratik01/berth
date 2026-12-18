import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension UTType { static let dockItem = UTType(exportedAs: "local.berth.item") }
extension RGBA {
    var swiftUI: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
    init(_ color: Color) {
        let value = NSColor(color).usingColorSpace(.sRGB) ?? .gray
        self.init(r: value.redComponent, g: value.greenComponent, b: value.blueComponent, a: value.alphaComponent)
    }
}

struct DockView: View {
    @EnvironmentObject var controller: DockController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let dockID: UUID

    var body: some View {
        if let dock = controller.dock(dockID) {
            let vertical = dock.isVertical
            let collapsed = controller.isCollapsed(dock)
            let stack = vertical ? AnyLayout(VStackLayout(spacing: dock.spacing)) : AnyLayout(HStackLayout(spacing: dock.spacing))
            VStack(spacing: 4) {
                if dock.showName, !collapsed { Text(dock.name).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                stack {
                    if dock.showHandle && !dock.locked { handle(vertical: vertical, size: dock.iconSize) }
                    if dock.collapsible { collapseButton(dock, vertical: vertical) }
                    if !collapsed {
                        ForEach(dock.items) { ItemView(dock: dock, item: $0) }
                        if dock.items.isEmpty {
                            Button { controller.chooseItems(for: dockID) } label: {
                                Image(systemName: "plus").font(.title2).frame(width: dock.iconSize, height: dock.iconSize).contentShape(Rectangle())
                            }
                            .help("Add apps, files or folders")
                            .accessibilityLabel("Add items to \(dock.name)")
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(10)
            .frame(minWidth: vertical ? nil : controller.fullLength(dock), minHeight: vertical ? controller.fullLength(dock) : nil)
            .background { DockBackground(dock: dock) }
            .overlay {
                if dock.effect != .none, !reduceMotion {
                    EffectView(effect: dock.effect).clipShape(RoundedRectangle(cornerRadius: dock.cornerRadius)).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: dock.cornerRadius))
            .contextMenu { dockMenu(dock) }
            .onDrop(of: [.dockItem, .fileURL, .url], isTargeted: nil) { providers in
                if controller.draggedItem != nil { controller.draggedItem = nil; return true }
                return Drop.load(providers) { urls in controller.update(dockID) { dock in urls.forEach { dock.add($0) } } }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(dock.name)
        }
    }

    private func handle(vertical: Bool, size: Double) -> some View {
        Capsule().fill(.secondary.opacity(0.5))
            .frame(width: vertical ? size * 0.5 : 4, height: vertical ? 4 : size * 0.5)
            .frame(width: vertical ? size : 10, height: vertical ? 10 : size)
            .overlay(DragHandle(dockID: dockID))
            .help("Drag to move this dock")
            .accessibilityHidden(true)
    }

    private func collapseButton(_ dock: Dock, vertical: Bool) -> some View {
        let name = vertical ? (dock.collapsed ? "chevron.down" : "chevron.up") : (dock.collapsed ? "chevron.right" : "chevron.left")
        return Button { controller.update(dockID) { $0.collapsed.toggle() } } label: {
            Image(systemName: name).frame(width: vertical ? dock.iconSize : 16, height: vertical ? 16 : dock.iconSize).contentShape(Rectangle())
        }
        .accessibilityLabel(dock.collapsed ? "Expand \(dock.name)" : "Collapse \(dock.name)")
    }

    @ViewBuilder private func dockMenu(_ dock: Dock) -> some View {
        Button("Add Items…") { controller.chooseItems(for: dockID) }
        Menu("Add Widget") { WidgetMenu(dockID: dockID) }
        Divider()
        Toggle("Hide Automatically", isOn: Binding(get: { dock.autohide }, set: { on in controller.update(dockID) { $0.autohide = on } }))
        Toggle("Lock Position", isOn: Binding(get: { dock.locked }, set: { on in controller.update(dockID) { $0.locked = on } }))
        Button("Hide This Dock") { controller.update(dockID) { $0.visible = false } }
        Divider()
        Button("Dock Settings…") { Screens.manager(select: dockID) }
        Button("Remove Dock…") { controller.removeDock(dockID) }
    }
}

struct WidgetMenu: View {
    @EnvironmentObject var controller: DockController
    let dockID: UUID
    var body: some View {
        ForEach(WidgetKind.allCases, id: \.self) { kind in
            Button { add(kind) } label: { Label(kind.title, systemImage: kind.symbol) }
        }
    }
    private func add(_ kind: WidgetKind) {
        let item = DockItem(widget: WidgetConfig(kind: kind.rawValue))
        controller.update(dockID) { $0.items.append(item) }
        if [.link, .folderStack, .stripe, .appGroup].contains(kind) { Screens.item(item.id, in: dockID) }
        if [.liveDock, .spaceApps].contains(kind), !Permission.accessibility { Permission.askAccessibility() }
    }
}

struct DockBackground: View {
    let dock: Dock
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: dock.cornerRadius)
        Group {
            if dock.background == .solid {
                shape.fill(dock.color.swiftUI)
            } else {
                switch dock.material {
                case .light: shape.fill(.ultraThinMaterial)
                case .medium: shape.fill(.regularMaterial)
                case .strong: shape.fill(.ultraThickMaterial)
                }
            }
        }
        .opacity(dock.opacity)
        .overlay { if dock.border { shape.strokeBorder(dock.borderColor.swiftUI, lineWidth: dock.borderWidth) } }
    }
}

enum Drop {
    /// Loads every file or web address, then calls back once on the main thread.
    static func load(_ providers: [NSItemProvider], done: @escaping @MainActor ([URL]) -> Void) -> Bool {
        let usable = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        guard !usable.isEmpty else { return false }
        Task { @MainActor in
            var urls: [URL] = []
            for provider in usable {
                if let url = await withCheckedContinuation({ reply in _ = provider.loadObject(ofClass: URL.self) { url, _ in reply.resume(returning: url) } }) { urls.append(url) }
            }
            if !urls.isEmpty { done(urls) }
        }
        return true
    }
}
