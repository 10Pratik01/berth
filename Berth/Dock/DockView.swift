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

/// Where each magnifiable icon sits in the bar, keyed by its slot: an item's ID, or for widgets that show
/// several apps, the item's ID with the app's path, so each of their apps magnifies on its own.
struct ItemFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

extension DockItem {
    /// Widgets that lay out an icon per app, like the macOS Dock widget.
    var showsApps: Bool { [.liveDock, .spaceApps].contains(widget?.type) }
    func slot(_ path: String) -> String { id.uuidString + path }
}

/// Lets icons inside a widget magnify one by one with the rest of the dock.
struct MagnifySlots {
    let motion: Motion
    let row: MagnifiedRow
    let vertical: Bool
    let anchor: UnitPoint
    func effect(_ slot: String) -> Magnifying { Magnifying(motion: motion, index: row.ids.firstIndex(of: slot), row: row, vertical: vertical, anchor: anchor) }
}

extension EnvironmentValues { @Entry var magnifySlots: MagnifySlots? = nil }

struct DockView: View {
    @EnvironmentObject var controller: DockController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let dockID: UUID
    /// True from the moment icons start growing until they have settled back.
    @State private var magnifying = false
    /// Where the pointer is and how far icons have grown. Only the icons' transforms and the background read it,
    /// so a pointer move redraws them alone instead of rebuilding the dock and every icon.
    @State private var motion = Motion()
    /// Item frames and bar size measured at rest, in the bar's own coordinates.
    @State private var frames: [String: CGRect] = [:]
    @State private var barSize = CGSize.zero
    /// The newest measurements, kept even while magnifying, so a reset never leaves stale ones in use.
    /// A plain object, not view state: it changes on every magnified frame and must not cause redraws itself.
    private final class Latest { var frames: [String: CGRect] = [:]; var bar = CGSize.zero }
    @State private var latest = Latest()

    var body: some View {
        if var dock = controller.dock(dockID) {
            let _ = dock.iconSize = controller.iconSize(dock)
            let vertical = dock.isVertical
            let row = row(dock)
            let edge = controller.growEdge(dock)
            let collapsed = controller.isCollapsed(dock)
            let stack = vertical ? AnyLayout(VStackLayout(spacing: dock.spacing)) : AnyLayout(HStackLayout(spacing: dock.spacing))
            VStack(spacing: 4) {
                if dock.showName, !collapsed { Text(dock.name).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                stack {
                    // Controls before the items move out with the row's start.
                    if dock.showHandle && !dock.locked { handle(vertical: vertical, size: dock.iconSize).modifier(magnified(row, index: -1, edge, vertical)) }
                    if dock.collapsible { collapseButton(dock, vertical: vertical).modifier(magnified(row, index: -1, edge, vertical)) }
                    if !collapsed {
                        ForEach(dock.items) { item in
                            // A widget showing several apps doesn't magnify as one; each of its icons does.
                            let apps = item.showsApps
                            ItemView(dock: dock, item: item)
                                .background(GeometryReader { Color.clear.preference(key: ItemFrames.self, value: apps ? [:] : [item.id.uuidString: $0.frame(in: .named("bar"))]) })
                                // No zIndex: it is a layout input, so changing it per pointer move laid the dock out again.
                                // Neighbours are pushed apart by exactly their growth, so icons don't overlap anyway.
                                .modifier(magnified(row, index: apps ? nil : row.ids.firstIndex(of: item.id.uuidString), edge, vertical))
                                .environment(\.magnifySlots, apps ? MagnifySlots(motion: motion, row: row, vertical: vertical, anchor: anchor(edge)) : nil)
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
            .onPreferenceChange(ItemFrames.self) { measured in MainActor.assumeIsolated { latest.frames = measured; if !magnifying { frames = measured } } }
            .background(GeometryReader { geometry in
                Color.clear.onChange(of: geometry.size, initial: true) { _, size in latest.bar = size; if !magnifying { barSize = size } }
            })
            .frame(width: magnifiedSize(dock).width, height: magnifiedSize(dock).height, alignment: magnifiedSize(dock).alignment)
            // Drawn in the dock's whole frame, so it can stretch with the icons without anything being laid out again.
            .background { MagnifiedBackground(motion: motion, dock: dock, row: row, bar: dock.magnify ? barSize : .zero, edge: edge, vertical: vertical) }
            .onContinuousHover { phase in hover(phase, dock) }
            .onChange(of: magnifying) { _, on in
                // Items added while magnifying, such as a file dropped on the dock, were measured meanwhile.
                if !on { frames = latest.frames; barSize = latest.bar }
                controller.magnifiers[dockID] = on ? { if let dock = controller.dock(dockID) { hover(.active(.zero), dock) } } : nil
            }
            .onDisappear { controller.magnifiers[dockID] = nil }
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

    /// The items at rest, while magnifying; empty otherwise, which leaves every item as it is.
    private func row(_ dock: Dock) -> MagnifiedRow {
        guard dock.magnify, magnifying else { return MagnifiedRow() }
        // In order along the dock, including each app of a widget that shows several.
        let ids = frames.keys.sorted { dock.isVertical ? frames[$0]!.midY < frames[$1]!.midY : frames[$0]!.midX < frames[$1]!.midX }
        let half = (dock.isVertical ? barSize.height : barSize.width) / 2
        return MagnifiedRow(ids: ids,
                            centers: ids.map { id in Double(dock.isVertical ? frames[id]!.midY : frames[id]!.midX) - half },
                            lengths: ids.map { id in Double(dock.isVertical ? frames[id]!.height : frames[id]!.width) },
                            size: dock.iconSize, top: dock.magnifyScale)
    }

    private func magnified(_ row: MagnifiedRow, index: Int?, _ edge: Edge, _ vertical: Bool) -> Magnifying {
        Magnifying(motion: motion, index: index, row: row, vertical: vertical, anchor: anchor(edge))
    }

    /// While magnifying, the dock takes an exact size: the bar at rest plus room for the grown icons, with the bar
    /// pinned to its edge. A fixed size can't wobble by fractions of a pixel as icons grow, so the window never moves.
    private func magnifiedSize(_ dock: Dock) -> (width: CGFloat?, height: CGFloat?, alignment: Alignment) {
        // Always the size with room, so starting or stopping magnification changes nothing here; the window
        // around the view grows or shrinks instead, so the bar can't jump while SwiftUI catches up.
        guard dock.magnify else { return (nil, nil, .center) }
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
        if case .ended = phase, magnifying, controller.windowFrame(dockID)?.contains(mouse) == true { return }
        // Icons don't grow while the dock slides in, so the edge of the screen doesn't magnify then shrink them.
        if controller.isSliding(dockID), !magnifying { return }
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
        let started = magnifying && !motion.leaving
        let reach = started ? thickness + (dock.magnifyScale - 1) * dock.iconSize : thickness
        let extent = started ? (length + Magnify.room(size: dock.iconSize, top: dock.magnifyScale)) / 2 : length / 2
        guard across >= -2, across <= reach, abs(along) <= extent else { return stop() }
        if started {
            // Follows the pointer directly, as the macOS Dock does; smoothing it doubled the frames drawn.
            // SwiftUI's hover and the controller's mouse monitor both report the same moves.
            if motion.pointer != along { motion.pointer = along }
            return
        }
        motion.pointer = along
        if !magnifying {
            magnifying = true
            controller.setMagnifying(dockID, true)
        }
        motion.leaving = false
        withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.85)) { motion.strength = 1 }
    }

    private func resetMagnification() {
        frames = latest.frames
        barSize = latest.bar
        guard magnifying else { return }
        motion.leaving = false
        magnifying = false
        motion.strength = 0
        controller.setMagnifying(dockID, false)
    }

    /// Icons shrink back first; the window returns to its normal size once they have.
    private func stop() {
        guard magnifying, !motion.leaving else { return }
        motion.leaving = true
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { motion.strength = 0 } completion: {
            guard motion.leaving else { return }
            motion.leaving = false
            magnifying = false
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

@Observable final class Motion {
    /// The pointer's distance from the bar's centre along the dock.
    var pointer = 0.0
    /// 0...1, eased in and out so icons grow and settle smoothly.
    var strength = 0.0
    /// Set while icons shrink back after the pointer left; cleared if it returns first.
    @ObservationIgnored var leaving = false
}

/// Reads the pointer for one item, so only this modifier, not the item, updates as the pointer moves.
struct Magnifying: ViewModifier {
    let motion: Motion
    let index: Int?
    let row: MagnifiedRow
    let vertical: Bool
    let anchor: UnitPoint
    func body(content: Content) -> some View {
        content.modifier(MagnifiedItem(pointer: motion.pointer, strength: motion.strength, index: index, row: row, vertical: vertical, anchor: anchor))
    }
}

struct MagnifiedBackground: View {
    let motion: Motion
    let dock: Dock
    let row: MagnifiedRow
    let bar: CGSize
    let edge: Edge
    let vertical: Bool
    var body: some View {
        DockBackground(dock: dock, shape: BarShape(pointer: motion.pointer, strength: motion.strength, row: row, bar: bar, edge: edge, vertical: vertical, radius: dock.cornerRadius))
    }
}

/// Where a magnifying dock's items sit at rest, relative to the bar's centre along the dock.
struct MagnifiedRow: Equatable {
    var ids: [String] = []
    var centers: [Double] = []
    var lengths: [Double] = []
    var size = 0.0
    var top = 1.0
    func spread(_ pointer: Double, _ strength: Double) -> (scales: [Double], shifts: [Double], growth: Double)? {
        guard !ids.isEmpty, strength > 0 else { return nil }
        return Magnify.spread(centers: centers, lengths: lengths, pointer: pointer, size: size, top: top, strength: strength)
    }
}

/// Grows an item about its anchor and moves it along the dock to make room for its neighbours.
/// A drawing-time transform: SwiftUI animates it frame by frame without laying the dock out again.
struct MagnifiedItem: GeometryEffect {
    var pointer: Double
    var strength: Double
    /// The item's place in the row; -1 for controls before every item, nil to leave it alone.
    let index: Int?
    let row: MagnifiedRow
    let vertical: Bool
    let anchor: UnitPoint
    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(pointer, strength) }
        set { pointer = newValue.first; strength = newValue.second }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        guard let index, let spread = row.spread(pointer, strength) else { return ProjectionTransform() }
        let scale = row.ids.indices.contains(index) ? spread.scales[index] : 1
        let shift = row.ids.indices.contains(index) ? spread.shifts[index] : -spread.growth / 2
        let x = anchor.x * size.width, y = anchor.y * size.height
        return ProjectionTransform(CGAffineTransform(translationX: -x, y: -y)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: x + (vertical ? 0 : shift), y: y + (vertical ? shift : 0))))
    }
}

/// The bar's outline within the dock's frame, longer by however much the magnified icons have grown.
/// With no `bar` size it fills its frame, as at rest.
struct BarShape: InsettableShape {
    var pointer: Double
    var strength: Double
    let row: MagnifiedRow
    let bar: CGSize
    let edge: Edge
    let vertical: Bool
    let radius: Double
    var inset = 0.0
    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(pointer, strength) }
        set { pointer = newValue.first; strength = newValue.second }
    }
    func path(in rect: CGRect) -> Path {
        var box = rect
        if bar != .zero {
            let growth = row.spread(pointer, strength)?.growth ?? 0
            let width = vertical ? bar.width : bar.width + growth
            let height = vertical ? bar.height + growth : bar.height
            box = CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
            switch edge {
            case .bottom: box.origin.y = rect.maxY - height
            case .top: box.origin.y = rect.minY
            case .left: box.origin.x = rect.minX
            case .right: box.origin.x = rect.maxX - width
            }
        }
        return RoundedRectangle(cornerRadius: radius).path(in: box.insetBy(dx: inset, dy: inset))
    }
    func inset(by amount: CGFloat) -> BarShape { var shape = self; shape.inset += amount; return shape }
}

struct DockBackground<S: InsettableShape>: View {
    let dock: Dock
    let shape: S
    var body: some View {
        Group {
            switch dock.background {
            case .solid: shape.fill(dock.color.swiftUI)
            case .glass:
                // Liquid Glass, as the macOS Dock uses; older systems get the closest blur.
                if #available(macOS 26.0, *) { Color.clear.glassEffect(.regular, in: shape) } else { shape.fill(.regularMaterial) }
            case .blur:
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

