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

private struct ItemFrames: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) { value.merge(nextValue()) { $1 } }
}

struct DockView: View {
    @EnvironmentObject var controller: DockController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let dockID: UUID
    /// The pointer's distance from the bar's centre along the dock while it magnifies, nil otherwise.
    @State private var pointer: Double?
    /// 0...1, eased in and out so icons grow and settle smoothly.
    @State private var strength = 0.0
    /// Set while icons shrink back after the pointer left; cleared if it returns first.
    @State private var leaving = false
    /// Item frames and bar size measured at rest, in the bar's own coordinates.
    @State private var frames: [UUID: CGRect] = [:]
    @State private var barSize = CGSize.zero
    /// The newest measurements, kept even while magnifying, so a reset never leaves stale ones in use.
    /// A plain object, not view state: it changes on every magnified frame and must not cause redraws itself.
    private final class Latest { var frames: [UUID: CGRect] = [:]; var bar = CGSize.zero }
    @State private var latest = Latest()

    var body: some View {
        if var dock = controller.dock(dockID) {
            let _ = dock.iconSize = controller.iconSize(dock)
            let vertical = dock.isVertical
            let scales = magnification(dock)
            let collapsed = controller.isCollapsed(dock)
            let stack = vertical ? AnyLayout(VStackLayout(spacing: dock.spacing)) : AnyLayout(HStackLayout(spacing: dock.spacing))
            VStack(spacing: 4) {
                if dock.showName, !collapsed { Text(dock.name).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                stack {
                    if dock.showHandle && !dock.locked { handle(vertical: vertical, size: dock.iconSize) }
                    if dock.collapsible { collapseButton(dock, vertical: vertical) }
                    if !collapsed {
                        ForEach(dock.items) { item in
                            let scale = scales[item.id] ?? 1
                            let length = (vertical ? frames[item.id]?.height : frames[item.id]?.width) ?? 0
                            ItemView(dock: dock, item: item)
                                .background(GeometryReader { Color.clear.preference(key: ItemFrames.self, value: [item.id: $0.frame(in: .named("bar"))]) })
                                .scaleEffect(scale, anchor: anchor(controller.growEdge(dock)))
                                .padding(vertical ? .vertical : .horizontal, (scale - 1) * length / 2)
                                .zIndex(scale)
                        }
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
                return Drop.load(providers) { urls in controller.update(dockID) { dock in urls.map(Dock.pinned).forEach { dock.add($0) } } }
            }
            .coordinateSpace(name: "bar")
            .onPreferenceChange(ItemFrames.self) { measured in MainActor.assumeIsolated { latest.frames = measured; if pointer == nil { frames = measured } } }
            .background(GeometryReader { geometry in
                Color.clear.onChange(of: geometry.size, initial: true) { _, size in latest.bar = size; if pointer == nil { barSize = size } }
            })
            .frame(width: magnifiedSize(dock).width, height: magnifiedSize(dock).height, alignment: magnifiedSize(dock).alignment)
            .onContinuousHover { phase in hover(phase, dock) }
            // Sizes measured for the old edge are wrong for the new one, e.g. after dragging from the side to the bottom.
            .onChange(of: controller.growEdge(dock)) { resetMagnification() }
            .onChange(of: dock.isVertical) { resetMagnification() }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(dock.name)
        }
    }

    // MARK: Magnification

    private func anchor(_ edge: Edge) -> UnitPoint {
        switch edge { case .bottom: .bottom; case .top: .top; case .left: .leading; case .right: .trailing }
    }

    private func magnification(_ dock: Dock) -> [UUID: Double] {
        guard dock.magnify, let pointer else { return [:] }
        let ids = dock.items.map(\.id).filter { frames[$0] != nil }
        let half = (dock.isVertical ? barSize.height : barSize.width) / 2
        let centers = ids.map { id in (dock.isVertical ? frames[id]!.midY : frames[id]!.midX) - half }
        let lengths = ids.map { id in dock.isVertical ? frames[id]!.height : frames[id]!.width }
        let scales = Magnify.scales(centers: centers.map(Double.init), lengths: lengths.map(Double.init), pointer: pointer, size: dock.iconSize, top: dock.magnifyScale)
            .map { 1 + ($0 - 1) * strength }
        return Dictionary(uniqueKeysWithValues: zip(ids, scales))
    }

    /// While magnifying, the dock takes an exact size: the bar at rest plus room for the grown icons, with the bar
    /// pinned to its edge. A fixed size can't wobble by fractions of a pixel as icons grow, so the window never moves.
    private func magnifiedSize(_ dock: Dock) -> (width: CGFloat?, height: CGFloat?, alignment: Alignment) {
        guard dock.magnify, pointer != nil else { return (nil, nil, .center) }
        let reserve = controller.reserve(controller.dock(dockID) ?? dock)
        let width = barSize.width + (dock.isVertical ? reserve.across : reserve.along)
        let height = barSize.height + (dock.isVertical ? reserve.along : reserve.across)
        let alignment: Alignment = switch controller.growEdge(dock) { case .bottom: .bottom; case .top: .top; case .left: .leading; case .right: .trailing }
        return (width, height, alignment)
    }

    /// Positions come from the screen, not the view, because the view's own coordinates shift as room is added.
    private func hover(_ phase: HoverPhase, _ dock: Dock) {
        let mouse = NSEvent.mouseLocation
        // A window that resizes under the pointer is told the pointer left; it hasn't.
        if case .ended = phase, pointer != nil, controller.windowFrame(dockID)?.contains(mouse) == true { return }
        guard dock.magnify, case .active = phase, controller.draggedItem == nil, let bar = controller.barFrame(dockID) else { return stop() }
        let edge = controller.growEdge(dock)
        // Bar coordinates run downward on screen for vertical docks.
        let along = dock.isVertical ? bar.midY - mouse.y : mouse.x - bar.midX
        let across: Double = switch edge {
        case .bottom: mouse.y - bar.minY
        case .top: bar.maxY - mouse.y
        case .left: mouse.x - bar.minX
        case .right: bar.maxX - mouse.x
        }
        let thickness = dock.isVertical ? bar.width : bar.height
        let length = dock.isVertical ? bar.height : bar.width
        // Starting needs the pointer on the bar; staying allows the grown icons, so the edge can't flicker.
        let started = pointer != nil && !leaving
        let reach = started ? thickness + (dock.magnifyScale - 1) * dock.iconSize : thickness
        let extent = started ? (length + Magnify.room(size: dock.iconSize, top: dock.magnifyScale)) / 2 : length / 2
        guard across >= -2, across <= reach, abs(along) <= extent else { return stop() }
        if started {
            // Each pointer reading blends into the next instead of jumping.
            withAnimation(reduceMotion ? nil : .interactiveSpring(response: 0.14, dampingFraction: 0.9)) { pointer = along }
            return
        }
        if pointer == nil {
            pointer = along
            controller.setMagnifying(dockID, true)
        } else { pointer = along }
        leaving = false
        withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.85)) { strength = 1 }
    }

    private func resetMagnification() {
        frames = latest.frames
        barSize = latest.bar
        guard pointer != nil else { return }
        leaving = false
        pointer = nil
        strength = 0
        controller.setMagnifying(dockID, false)
    }

    /// Icons shrink back first; the window returns to its normal size once they have.
    private func stop() {
        guard pointer != nil, !leaving else { return }
        leaving = true
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { strength = 0 } completion: {
            guard leaving else { return }
            leaving = false
            pointer = nil
            controller.setMagnifying(dockID, false)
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
        let name: String
        if vertical { name = dock.collapsed ? "chevron.down" : "chevron.up" } else { name = dock.collapsed ? "chevron.right" : "chevron.left" }
        return Button { controller.update(dockID) { $0.collapsed.toggle() } } label: {
            Image(systemName: name).frame(width: vertical ? dock.iconSize : 16, height: vertical ? 16 : dock.iconSize).contentShape(Rectangle())
        }
        .accessibilityLabel(dock.collapsed ? "Expand \(dock.name)" : "Collapse \(dock.name)")
    }

    @ViewBuilder private func dockMenu(_ dock: Dock) -> some View {
        Button("Add Items…") { controller.chooseItems(for: dockID) }
        Menu("Add Widget") { WidgetMenu(dockID: dockID) }
        Divider()
        Button(dock.autohide ? "Turn Hiding Off" : "Turn Hiding On") { controller.update(dock.id) { $0.autohide.toggle() } }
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
        if [.link, .folderStack, .stripe, .appGroup, .weather].contains(kind) { Screens.item(item.id, in: dockID) }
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
