import AppKit
import SwiftUI

struct WidgetView: View {
    @EnvironmentObject var controller: DockController
    @EnvironmentObject var live: LiveState
    let dock: Dock
    let item: DockItem
    let config: WidgetConfig
    @State private var anchor = Anchor.Box()
    @Environment(\.magnifySlots) private var slots

    private var size: Double { dock.iconSize }

    var body: some View {
        switch config.type {
        case .clock: ClockWidget(config: config, size: size)
        case .spacer:
            Color.clear.frame(width: dock.isVertical ? size : size * config.length, height: dock.isVertical ? size * config.length : size)
                .contentShape(Rectangle()).accessibilityHidden(true)
        case .divider:
            RoundedRectangle(cornerRadius: 1).fill(config.color.swiftUI)
                .frame(width: dock.isVertical ? size * max(config.length, 0.2) : config.thickness, height: dock.isVertical ? config.thickness : size * max(config.length, 0.2))
                .frame(width: dock.isVertical ? size : 10, height: dock.isVertical ? 10 : size)
                .contentShape(Rectangle()).accessibilityHidden(true)
        case .link: tile(linkTitle) { if let url = Link.url(config.link) { Launcher.open(url) } else { Screens.item(item.id, in: dock.id) } }
        case .finder:
            tile("Finder", image: NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder").map(Icons.file)) {
                if !config.alwaysNewWindow, config.folders.isEmpty, let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
                    AppWindows.click(finder, action: controller.state.settings.click)
                } else { Launcher.open(config.folders.first ?? .homeDirectory) }
            }
        case .trash:
            let count = live.trashCount
            tile("Trash", symbol: (count ?? 0) > 0 ? "trash.fill" : "trash", count: config.showCount ? count : nil) {
                popup(TrashPopup(controller: controller))
            }
        case .folderStack: tile("Folders", symbol: "square.stack.fill") { popup(FolderPopup(folders: config.folders)) }
        case .shelf:
            tile("Shelf", symbol: config.files.isEmpty ? "tray" : "tray.full.fill", count: config.files.count) {
                popup(ShelfPopup(controller: controller, itemID: item.id, dockID: dock.id))
            }
        case .publicIP: TextWidget(source: .ip, config: config, itemID: item.id, size: size)
        case .stripe: TextWidget(source: .stripe, config: config, itemID: item.id, size: size)
        case .pet: PetWidget(config: config, size: size) { controller.updateWidget(item.id, in: dock.id) { $0.playedAt = Date() } }
        case .liveDock: apps(liveApps, empty: config.liveMode == .wholeDock && !Permission.accessibility ? "Needs Accessibility" : "No apps")
        case .spaceApps: apps(live.spaceApps.filter { config.includeMinimized || !$0.dimmed }, empty: "No windows")
        case .appGroup:
            let title = item.customName.isEmpty ? "App group" : item.customName
            Button { if config.apps.isEmpty { Screens.item(item.id, in: dock.id) } else { AppGroupLauncher.open(config) } } label: {
                VStack(spacing: 2) {
                    AppGroupIcon(apps: config.apps, size: size)
                    if item.showName { Text(title).font(.caption2).lineLimit(1).frame(maxWidth: size + 16) }
                    Color.clear.frame(width: 4, height: 4)
                }
                .contentShape(Rectangle())
            }
            .help(config.apps.isEmpty ? "Choose the apps for this group" : "Open " + config.apps.map { $0.deletingPathExtension().lastPathComponent }.joined(separator: ", "))
            .accessibilityLabel(title)
        case .nowPlaying: NowPlayingWidget(size: size, vertical: dock.isVertical, allSources: config.allSources)
        case .systemStats: StatsWidget(config: config, size: size)
        case .privacy: PrivacyWidget(size: size, vertical: dock.isVertical)
        case .clipboard: tile(item.customName.isEmpty ? "Clipboard history" : item.customName, symbol: "doc.on.clipboard", count: nil) {
            popup(ClipboardPopup())
        }
        case .weather:
            WeatherWidget(config: config, size: size) {
                let settings = { Screens.item(item.id, in: dock.id) }
                if config.place.isEmpty { settings() } else { popup(WeatherPopup(config: config, settings: settings)) }
            }
        case nil: Image(systemName: "questionmark.square.dashed").frame(width: size, height: size).help("This widget needs a newer version of Berth")
        }
    }

    private var linkTitle: String { item.customName.isEmpty ? Link.url(config.link)?.host() ?? "Set a website" : item.customName }

    private var liveApps: [LiveApp] {
        if config.liveMode == .runningApps { return live.running }
        let pinned = live.dockApps
        return pinned + live.running.filter { app in !pinned.contains { $0.url.path == app.url.path } }
    }

    private func popup(_ content: some View) { Popup.shared.toggle(item.id, dock: dock.id, at: anchor.frame, content: content) }

    private func tile(_ name: String, image: NSImage? = nil, symbol: String = "globe", count: Int? = nil, action: @escaping () -> Void) -> some View {
        let title = item.customName.isEmpty ? name : item.customName
        return Button(action: action) {
            VStack(spacing: 2) {
                Group {
                    if let image = Icons.custom(item.icon) ?? image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit) }
                    else if !config.symbol.isEmpty, NSImage(systemSymbolName: config.symbol, accessibilityDescription: nil) == nil {
                        Text(config.symbol.prefix(3)).font(.system(size: size * 0.5)).minimumScaleFactor(0.4)
                    } else { Image(systemName: config.symbol.isEmpty ? symbol : config.symbol).font(.system(size: size * 0.5)) }
                }
                .foregroundStyle((item.tint ?? dock.tint)?.swiftUI ?? .primary)
                .frame(width: size, height: size)
                .overlay(alignment: .topTrailing) {
                    if let count, count > 0 { Text("\(count)").font(.caption2.bold()).padding(.horizontal, 5).background(.thickMaterial, in: Capsule()) }
                }
                if item.showName { Text(title).font(.caption2).lineLimit(1).frame(maxWidth: size + 16) }
                Color.clear.frame(width: 4, height: 4)
            }
            .contentShape(Rectangle())
        }
        .background(Anchor(box: anchor, dockID: dock.id))
        .help(title)
        .accessibilityLabel(title)
        .accessibilityValue(count.map { "\($0) items" } ?? "")
    }

    @ViewBuilder private func apps(_ list: [LiveApp], empty: String) -> some View {
        let shown = list.filter { !config.excluded.contains($0.url.path) }
        let stack = dock.isVertical ? AnyLayout(VStackLayout(spacing: dock.spacing)) : AnyLayout(HStackLayout(spacing: dock.spacing))
        if shown.isEmpty { Text(empty).font(.caption).foregroundStyle(.secondary) }
        stack {
            ForEach(shown) { app in
                AppIcon(dock: dock, owner: item.id, url: app.url, title: app.name, image: Icons.file(app.url), tint: item.tint, dimmed: app.dimmed, showName: item.showName) { _ in
                    Popup.shared.close()
                    if let running = LiveState.shared.app(at: app.url) { AppWindows.click(running, action: config.click) } else { Launcher.open(app.url) }
                }
                .contextMenu {
                    if let running = live.app(at: app.url) { Button("Quit \(app.name)") { running.terminate() } }
                    Button("Hide from This Widget") { controller.updateWidget(item.id, in: dock.id) { $0.excluded.append(app.url.path) } }
                    Button("Customize Widget…") { Screens.item(item.id, in: dock.id) }
                    Button("Remove Widget") { controller.removeItem(item, from: dock.id) }
                }
                .background(GeometryReader { Color.clear.preference(key: ItemFrames.self, value: slots == nil ? [:] : [item.slot(app.url.path): $0.frame(in: .named("bar"))]) })
                .modifier(SlotEffect(slots: slots, slot: item.slot(app.url.path)))
            }
        }
    }
}

struct ClockWidget: View {
    let config: WidgetConfig
    let size: Double

    var body: some View {
        TimelineView(.periodic(from: Calendar.current.startOfDay(for: .now), by: config.showSeconds ? 1 : 60)) { timeline in
            Button {
                if config.clockClick == .calendar, let calendar = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") { Launcher.open(calendar) }
            } label: {
                VStack(spacing: 1) {
                    Text(text(timeline.date, time)).font(.system(size: size * 0.36, weight: .semibold, design: .rounded)).monospacedDigit()
                    if config.showDate { Text(text(timeline.date, config.dateFormat.isEmpty ? "EEE d MMM" : config.dateFormat)).font(.system(size: size * 0.2)) }
                    if let zone = zone { Text(zone.identifier.split(separator: "/").last?.replacingOccurrences(of: "_", with: " ") ?? "").font(.system(size: size * 0.16)).foregroundStyle(.secondary) }
                }
                .fixedSize().frame(minWidth: size, minHeight: size).contentShape(Rectangle())
            }
        }
    }
    private var zone: TimeZone? { config.timeZone.isEmpty ? nil : TimeZone(identifier: config.timeZone) }
    private var time: String { (config.use24Hour ? "HH:mm" : "h:mm") + (config.showSeconds ? ":ss" : "") + (config.use24Hour ? "" : " a") }
    private func text(_ date: Date, _ format: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = format
        formatter.timeZone = zone ?? .current
        return formatter.string(from: date)
    }
}

/// A widget that shows a few lines fetched from the network. Clicking refreshes it.
struct TextWidget: View {
    enum Source { case ip, stripe }
    let source: Source
    let config: WidgetConfig
    let itemID: UUID
    let size: Double
    @State private var lines: [String] = []
    @State private var problem: String?
    @State private var refresh = 0

    var body: some View {
        Button { refresh += 1 } label: {
            VStack(spacing: 1) {
                Label(source == .ip ? "IP" : "Stripe", systemImage: source == .ip ? "network" : "creditcard").font(.system(size: size * 0.2)).foregroundStyle(.secondary)
                ForEach(problem.map { [$0] } ?? (lines.isEmpty ? ["…"] : lines), id: \.self) { Text($0).font(.system(size: size * 0.24, weight: .medium)).monospacedDigit() }
            }
            .fixedSize().frame(minWidth: size, minHeight: size).contentShape(Rectangle())
        }
        .help(problem ?? "Click to refresh")
        .contextMenu { if source == .ip, let ip = lines.first { Button("Copy \(ip)") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(ip, forType: .string) } } }
        .task(id: "\(refresh)-\(config.refreshMinutes)") {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(max(config.refreshMinutes, 1) * 60))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .stripeKeyChanged)) { _ in refresh += 1 }
    }

    private func load() async {
        do {
            switch source {
            case .ip:
                struct Reply: Decodable { var ip: String }
                guard let lookup = Services.url("PublicIP") else { throw URLError(.badURL) }
                lines = [try JSONDecoder().decode(Reply.self, from: try await get(URLRequest(url: lookup))).ip]
            case .stripe:
                guard let key = Keychain.read(itemID.uuidString) else { problem = "Add key"; return }
                var request = URLRequest(url: URL(string: "https://api.stripe.com/v1/balance")!)
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                let balance = try JSONDecoder().decode(Stripe.Balance.self, from: try await get(request))
                lines = balance.available.map { Stripe.format($0) } + balance.pending.filter { $0.amount != 0 }.map { "+\(Stripe.format($0)) pending" }
            }
            problem = nil
        } catch let error as URLError where error.code == .userAuthenticationRequired {
            problem = "Key rejected"
        } catch {
            // A load cut short because the widget went away is not a failure.
            if !error.isCancellation { problem = "Unavailable" }
        }
    }

    private func get(_ request: URLRequest) async throws -> Data {
        // Ephemeral: balances are never cached on disk.
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return data
        case 401, 403: throw URLError(.userAuthenticationRequired)
        default: throw URLError(.badServerResponse)
        }
    }
}
extension Notification.Name { static let stripeKeyChanged = Notification.Name("stripeKeyChanged") }

struct PetWidget: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let config: WidgetConfig
    let size: Double
    let play: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 300)) { timeline in
            let food = Pet.level(since: config.fedAt, now: timeline.date, hours: 12)
            let fun = Pet.level(since: config.playedAt, now: timeline.date, hours: 8)
            let area = CGSize(width: size * 1.6, height: size * (config.petStats ? 0.82 : 1))
            Button(action: play) {
                VStack(spacing: 2) {
                    PetSprite(size: area, sad: config.petStats && min(food, fun) < 0.25, playedAt: config.playedAt, still: reduceMotion)
                        .frame(width: area.width, height: area.height)
                    if config.petStats { HStack(spacing: 4) { bar(food, .orange); bar(fun, .pink) }.frame(width: size) }
                }
                .contentShape(Rectangle())
            }
            .help("\(config.petName): click to play, right-click to feed")
            .accessibilityLabel(config.petName)
            .accessibilityValue(config.petStats ? "Food \(Int(food * 100)) percent, fun \(Int(fun * 100)) percent" : "")
        }
    }

    private func bar(_ level: Double, _ color: Color) -> some View {
        GeometryReader { proxy in
            Capsule().fill(.primary.opacity(0.15)).overlay(alignment: .leading) { Capsule().fill(color).frame(width: proxy.size.width * level) }
        }
        .frame(height: 4)
    }
}

/// Magnifies one app of a widget, when the widget is in a magnifying dock.
private struct SlotEffect: ViewModifier {
    let slots: MagnifySlots?
    let slot: String
    func body(content: Content) -> some View {
        if let slots { content.modifier(slots.effect(slot)) } else { content }
    }
}
