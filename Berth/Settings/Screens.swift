import AppKit
import SwiftUI

/// Opens Berth's ordinary windows, one of each.
@MainActor
enum Screens {
    private static var windows: [String: NSWindow] = [:]
    static let selection = ManagerSelection()

    static func manager(select dock: UUID? = nil) {
        if let dock { selection.page = .dock(dock) }
        else if selection.page == nil { selection.page = DockController.shared.state.docks.first.map { .dock($0.id) } ?? .general }
        show("manager", "Berth", CGSize(width: 860, height: 620), ManagerView(selection: selection))
    }
    static func item(_ item: UUID, in dock: UUID) {
        windows.removeValue(forKey: "item")?.close()
        show("item", "Customize Item", CGSize(width: 460, height: 560), ItemSettings(dockID: dock, itemID: item))
    }
    static func welcome() { show("welcome", "Welcome to Berth", CGSize(width: 480, height: 470), WelcomeView()) }
    static func close(_ key: String) { windows.removeValue(forKey: key)?.close() }

    private static func show(_ key: String, _ title: String, _ size: CGSize, _ view: some View) {
        if windows[key] == nil {
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.title = title
            window.contentView = NSHostingView(rootView: view.environmentObject(DockController.shared).environmentObject(LiveState.shared))
            window.setContentSize(size)
            window.center()
            windows[key] = window
        }
        NSApp.activate()
        windows[key]?.makeKeyAndOrderFront(nil)
    }
}

enum Page: Hashable { case dock(UUID), profiles, general, previews, badges, icons, screens, permissions }
@MainActor final class ManagerSelection: ObservableObject { @Published var page: Page? }

struct ChoicePicker<Value: Choice>: View where Value.AllCases: RandomAccessCollection {
    let title: String
    @Binding var value: Value
    init(_ title: String, _ value: Binding<Value>) { self.title = title; _value = value }
    var body: some View { Picker(title, selection: $value) { ForEach(Value.allCases, id: \.self) { Text($0.label).tag($0) } } }
}

struct NumberSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step = 1.0
    var unit = ""
    init(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double = 1, unit: String = "") {
        self.title = title; _value = value; self.range = range; self.step = step; self.unit = unit
    }
    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: Binding(get: { value }, set: { value = ($0 / step).rounded() * step }), in: range).frame(width: 200).accessibilityLabel(title)
                Text(value.formatted(.number.precision(.fractionLength(0...2))) + unit).monospacedDigit().frame(width: 56, alignment: .trailing)
            }
        }
    }
}

struct ColorSetting: View {
    let title: String
    @Binding var value: RGBA
    init(_ title: String, _ value: Binding<RGBA>) { self.title = title; _value = value }
    var body: some View { ColorPicker(title, selection: Binding(get: { value.swiftUI }, set: { value = RGBA($0) })) }
}

struct TintSetting: View {
    @Binding var value: RGBA?
    var body: some View {
        Toggle("Tint", isOn: Binding(get: { value != nil }, set: { value = $0 ? RGBA(r: 0.2, g: 0.5, b: 1) : nil }))
        if let tint = value { ColorSetting("Tint color", Binding(get: { tint }, set: { value = $0 })) }
    }
}

struct ManagerView: View {
    @EnvironmentObject var controller: DockController
    @ObservedObject var selection: ManagerSelection

    var body: some View {
        NavigationSplitView {
            List(selection: $selection.page) {
                Section("Docks") {
                    ForEach(controller.state.docks) { dock in
                        Label(dock.name, systemImage: dock.visible ? "dock.rectangle" : "eye.slash").tag(Page.dock(dock.id))
                            .contextMenu {
                                Button("Duplicate") { controller.duplicate(dock.id) }
                                Button("Remove…") { controller.removeDock(dock.id) }
                            }
                    }
                    .onMove { controller.state.docks.move(fromOffsets: $0, toOffset: $1) }
                }
                Section("Berth") {
                    Label("Profiles", systemImage: "rectangle.stack").tag(Page.profiles)
                    Label("General", systemImage: "gearshape").tag(Page.general)
                    Label("Window previews", systemImage: "macwindow.on.rectangle").tag(Page.previews)
                    Label("Badges", systemImage: "app.badge").tag(Page.badges)
                    Label("Icons", systemImage: "photo.on.rectangle").tag(Page.icons)
                    Label("Screens", systemImage: "display.2").tag(Page.screens)
                    Label("Permissions", systemImage: "lock.shield").tag(Page.permissions)
                }
            }
            .navigationSplitViewColumnWidth(200)
            .safeAreaInset(edge: .bottom) {
                Button { selection.page = .dock(controller.addDock()) } label: { Label("New Dock", systemImage: "plus") }.padding(10)
            }
        } detail: {
            switch selection.page {
            case .dock(let id):
                if let dock = controller.dock(id) {
                    DockSettings(dock: Binding(get: { controller.dock(id) ?? dock }, set: { new in controller.update(id) { $0 = new } })).id(id)
                } else { ContentUnavailableView("No Dock Selected", systemImage: "dock.rectangle", description: Text("Pick a dock, or make a new one.")) }
            case .profiles: ProfileSettings()
            case .general, nil: GeneralSettings(settings: $controller.state.settings)
            case .previews: PreviewSettings(settings: $controller.state.settings)
            case .badges: BadgeSettings(settings: $controller.state.settings)
            case .icons: IconLibrary(select: nil)
            case .screens: ScreenSettings()
            case .permissions: PermissionSettings()
            }
        }
    }
}

struct DockSettings: View {
    @EnvironmentObject var controller: DockController
    @Binding var dock: Dock
    @State private var tab = "Items"

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Name", text: $dock.name).font(.title2).textFieldStyle(.plain).accessibilityLabel("Dock name")
                Toggle("Visible", isOn: $dock.visible).toggleStyle(.switch)
            }
            .padding([.horizontal, .top])
            Picker("Section", selection: $tab) { ForEach(["Items", "Look", "Position", "Behavior"], id: \.self) { Text($0) } }
                .pickerStyle(.segmented).labelsHidden().padding()
            switch tab {
            case "Items": items
            case "Look": Form { look }.formStyle(.grouped)
            case "Position": Form { position }.formStyle(.grouped)
            default: Form { behavior }.formStyle(.grouped)
            }
        }
    }

    private var items: some View {
        VStack {
            List {
                ForEach(dock.items) { item in
                    HStack {
                        if let kind = item.widget?.type { Image(systemName: kind.symbol).frame(width: 24) }
                        else { Image(nsImage: Icons.image(item)).resizable().frame(width: 24, height: 24) }
                        Text(item.title)
                        Spacer()
                        Button("Customize…") { Screens.item(item.id, in: dock.id) }
                        Button { controller.removeItem(item, from: dock.id) } label: { Image(systemName: "trash") }.accessibilityLabel("Remove \(item.title)")
                    }
                }
                .onMove { dock.items.move(fromOffsets: $0, toOffset: $1) }
            }
            .overlay { if dock.items.isEmpty { ContentUnavailableView("Nothing here yet", systemImage: "square.dashed", description: Text("Drop apps, files or folders here.")) } }
            .onDrop(of: [.fileURL, .url], isTargeted: nil) { Drop.load($0) { urls in controller.update(dock.id) { dock in urls.map(Dock.pinned).forEach { dock.add($0) } } } }
            HStack {
                Button("Add Items…") { controller.chooseItems(for: dock.id) }
                Menu("Add Widget") { WidgetMenu(dockID: dock.id) }.fixedSize()
                Spacer()
            }
            .padding([.horizontal, .bottom])
        }
    }

    @ViewBuilder private var look: some View {
        Section("Icons") {
            NumberSlider("Size", $dock.iconSize, 24...128, unit: " pt")
            NumberSlider("Spacing", $dock.spacing, 0...40, unit: " pt")
            TintSetting(value: $dock.tint)
        }
        Section {
            Toggle("Magnify icons under the pointer", isOn: $dock.magnify)
            if dock.magnify { NumberSlider("Largest size", $dock.magnifyScale, 1.2...2.5, step: 0.1, unit: "×") }
        } header: { Text("Magnification") } footer: {
            if controller.fit[dock.id] != nil { Text("This dock has more items than fit on its screen, so its icons are shown smaller.") }
        }
        Section("Background") {
            ChoicePicker("Style", $dock.background)
            switch dock.background {
            case .solid: ColorSetting("Color", $dock.color)
            case .blur: ChoicePicker("Blur", $dock.material)
            case .glass: EmptyView()
            }
            NumberSlider("Opacity", $dock.opacity, 0...1, step: 0.05)
            NumberSlider("Corner radius", $dock.cornerRadius, 0...40, unit: " pt")
        }
        Section("Border") {
            Toggle("Show border", isOn: $dock.border)
            if dock.border { NumberSlider("Thickness", $dock.borderWidth, 0.5...6, step: 0.5, unit: " pt"); ColorSetting("Color", $dock.borderColor) }
        }
        Section("Extras") {
            Toggle("Show name", isOn: $dock.showName)
            Toggle("Show drag handle", isOn: $dock.showHandle)
            ChoicePicker("Effect", $dock.effect)
        }
    }

    @ViewBuilder private var position: some View {
        Section {
            ChoicePicker("Placement", $dock.placement)
            if dock.placement == .fixed {
                ChoicePicker("Edge", $dock.edge)
                NumberSlider("Along the edge", $dock.along, 0...1, step: 0.01)
                NumberSlider("Gap from edge", $dock.margin, 0...80, unit: " pt")
                Toggle("Fill the whole edge", isOn: $dock.fullWidth)
            } else {
                Toggle("Vertical", isOn: $dock.vertical)
                Button("Move Back to Default Position") { dock.origin = nil }
            }
            Toggle("Lock position", isOn: $dock.locked)
            Toggle("Keep behind windows, on the desktop", isOn: $dock.onDesktop)
        }
        Section {
            ForEach(controller.state.knownScreens) { screen in
                Toggle(screen.name, isOn: Binding(get: { dock.screens.contains { $0.id == screen.id } }, set: { on in
                    if on { dock.screens.append(screen) } else { dock.screens.removeAll { $0.id == screen.id } }
                }))
            }
        } header: { Text("Screens") } footer: {
            Text("A dock appears on one screen at a time: the first one you turned on that is connected. With none turned on, it uses the main screen.")
        }
    }

    @ViewBuilder private var behavior: some View {
        Section("Hiding") {
            Toggle("Hide automatically", isOn: $dock.autohide)
            if dock.autohide { ChoicePicker("Animation", $dock.hideStyle) }
            if !dock.autohide, dock.placement == .fixed {
                Toggle("Allow windows to overlap", isOn: Binding(get: { dock.windowsOverlap }, set: { on in
                    dock.windowsOverlap = on
                    if !on, !Permission.accessibility { Permission.askAccessibility() }
                }))
            }
            if dock.autohide || dock.expandOnHover { NumberSlider("Wait before hiding", $dock.hideDelay, 0...5, step: 0.1, unit: " s") }
            Toggle("Hide while an app is full screen", isOn: $dock.hideInFullscreen)
        }
        Section("Collapsing") {
            Toggle("Show collapse button", isOn: $dock.collapsible)
            if dock.collapsible { Toggle("Collapsed", isOn: $dock.collapsed); Toggle("Expand on hover", isOn: $dock.expandOnHover) }
        }
        Section {
            let display = Spaces.current().flatMap { Spaces.display(controller.screen(for: dock)?.identity?.id, in: $0) }
            if let display {
                LabeledContent("Desktops") {
                    HStack {
                        ForEach(1...max(display.count, dock.desktops.max() ?? 1), id: \.self) { number in
                            Toggle("\(number)", isOn: Binding(get: { dock.desktops.contains(number) }, set: { on in
                                if on { dock.desktops.append(number) } else { dock.desktops.removeAll { $0 == number } }
                            }))
                            .toggleStyle(.button).accessibilityLabel("Desktop \(number)")
                        }
                    }
                }
            } else {
                Text("This version of macOS doesn’t tell Berth which desktop is showing.").foregroundStyle(.secondary)
            }
            LabeledContent("While these apps are in front") {
                VStack(alignment: .trailing) {
                    ForEach(dock.frontApps, id: \.self) { id in
                        HStack {
                            Text(AppName.of(id))
                            Button { dock.frontApps.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless).accessibilityLabel("Remove \(AppName.of(id))")
                        }
                    }
                    Button("Add App…") { dock.frontApps += AppName.choose().filter { !dock.frontApps.contains($0) } }
                }
            }
        } header: { Text("Show only on") } footer: {
            Text("With no desktop selected the dock shows on every desktop. With no app added it shows whatever app is in front. Desktops are counted on the dock’s screen, in Mission Control order.")
        }
        Section {
            LabeledContent("Show or hide") { HotkeyField(hotkey: $dock.hotkey) }
            if let hotkey = dock.hotkey, controller.rejectedHotkeys.contains(hotkey.label) {
                Label("Another app or dock already uses this shortcut.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            Toggle("Hide again shortly after", isOn: $dock.hideAfterHotkey).disabled(dock.hotkey == nil)
        } header: { Text("Keyboard shortcut") }
    }
}

struct HotkeyField: NSViewRepresentable {
    @Binding var hotkey: Hotkey?

    final class Field: NSButton {
        var changed: ((Hotkey?) -> Void)?
        var current: Hotkey? { didSet { refresh() } }
        private var recording = false { didSet { refresh() } }
        override var acceptsFirstResponder: Bool { true }
        func refresh() {
            title = recording ? "Type a shortcut…" : current?.label ?? "Record Shortcut"
            setAccessibilityLabel("Keyboard shortcut: \(title)")
        }
        @objc func begin() { recording = true; window?.makeFirstResponder(self) }
        override func resignFirstResponder() -> Bool { recording = false; return super.resignFirstResponder() }
        override func performKeyEquivalent(with event: NSEvent) -> Bool { recording ? record(event) : super.performKeyEquivalent(with: event) }
        override func keyDown(with event: NSEvent) { if !recording || !record(event) { super.keyDown(with: event) } }

        private func record(_ event: NSEvent) -> Bool {
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 53 { recording = false; return true }
            if flags.isEmpty, [51, 117].contains(event.keyCode) { recording = false; changed?(nil); return true }
            guard !flags.subtracting(.shift).isEmpty else { NSSound.beep(); return true }
            let table: [(NSEvent.ModifierFlags, UInt32, String)] = [(.control, 0x1000, "⌃"), (.option, 0x0800, "⌥"), (.shift, 0x0200, "⇧"), (.command, 0x0100, "⌘")]
            let used = table.filter { flags.contains($0.0) }
            let names: [UInt16: String] = [49: "Space", 36: "↩", 48: "⇥", 123: "←", 124: "→", 125: "↓", 126: "↑", 51: "⌫", 122: "F1", 120: "F2", 99: "F3", 118: "F4",
                                           96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
            let key = names[event.keyCode] ?? event.charactersIgnoringModifiers?.uppercased() ?? "?"
            recording = false
            changed?(Hotkey(keyCode: UInt32(event.keyCode), modifiers: used.reduce(0) { $0 | $1.1 }, label: used.map(\.2).joined() + key))
            return true
        }
    }
    func makeNSView(context _: Context) -> Field {
        let field = Field(title: "", target: nil, action: #selector(Field.begin))
        field.target = field
        field.bezelStyle = .rounded
        field.toolTip = "Click, then press the keys. Delete clears it, Escape cancels."
        return field
    }
    func updateNSView(_ field: Field, context _: Context) { field.changed = { hotkey = $0 }; field.current = hotkey }
}

enum AppName {
    static func of(_ bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.deletingPathExtension().lastPathComponent ?? bundleID
    }
    /// Bundle identifiers of the apps the person picks.
    @MainActor static func choose() -> [String] { chooseURLs().compactMap { Bundle(url: $0)?.bundleIdentifier } }

    @MainActor static func chooseURLs() -> [URL] {
        let open = NSOpenPanel()
        open.directoryURL = Places.applications
        open.allowedContentTypes = [.application]
        open.allowsMultipleSelection = true
        NSApp.activate()
        guard open.runModal() == .OK else { return [] }
        return open.urls
    }
}

struct ProfileSettings: View {
    @EnvironmentObject var controller: DockController

    var body: some View {
        Form {
            Section {
                ForEach($controller.state.profiles) { binding in
                    let profile = binding.wrappedValue
                    HStack {
                        TextField("Name", text: binding.name).labelsHidden()
                        HotkeyField(hotkey: binding.hotkey).frame(width: 150)
                        Image(systemName: "checkmark").foregroundStyle(.green).frame(width: 16)
                            .opacity(controller.state.isActive(profile) ? 1 : 0)
                            .accessibilityHidden(!controller.state.isActive(profile)).accessibilityLabel("Active")
                        Button("Apply") { controller.applyProfile(profile.id) }
                        Button("Update") { binding.wrappedValue.shown = controller.state.docks.filter(\.visible).map(\.id) }
                            .help("Use the docks showing now")
                        Button { controller.state.profiles.removeAll { $0.id == profile.id } } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).accessibilityLabel("Delete \(profile.name)")
                    }
                    if let hotkey = profile.hotkey, controller.rejectedHotkeys.contains(hotkey.label) {
                        Label("Another app or dock already uses this shortcut.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                }
                if controller.state.profiles.isEmpty {
                    Text("No profiles yet.").foregroundStyle(.secondary)
                }
                Button("Save Docks Showing Now as Profile") {
                    controller.state.saveProfile(named: "Profile \(controller.state.profiles.count + 1)")
                }
            } header: { Text("Profiles") } footer: {
                Text("A profile remembers which docks are showing. Applying it shows those docks and hides the rest. Switch from the menu bar or with a shortcut.")
            }
        }
        .formStyle(.grouped)
    }
}
