import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct GeneralSettings: View {
    @EnvironmentObject var controller: DockController
    @Binding var settings: AppSettings
    @State private var loginItem = LoginItem.isOn

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Open Berth at login", isOn: Binding(get: { loginItem }, set: { on in
                    do { try LoginItem.set(on) } catch { controller.report(error) }
                    loginItem = LoginItem.isOn
                }))
                Toggle("Show this window when Berth opens", isOn: $settings.showManagerOnLaunch)
                ChoicePicker("Show Berth in", $settings.mode)
            }
            Section("Docks") {
                ChoicePicker("Clicking a running app", $settings.click)
                Toggle("Snap docks to screen edges while dragging", isOn: $settings.snapping)
            }
            Section {
                Toggle("Keep smaller windows clear of docks too", isOn: $settings.reserveOnMove)
                Toggle("Hide the macOS Dock", isOn: $settings.hideNativeDock)
            } header: { Text("Screen space") } footer: { Text("Large windows are kept clear of docks whose “Allow windows to overlap” is off. Hiding the macOS Dock restarts it. Your own Dock settings come back when you turn this off or quit Berth.") }
            Section { UpdateSection() } header: { Text("Updates") } footer: {
                Text("Checks Berth’s releases on GitHub only when you ask. An update is checked to be an intact Berth before it replaces this copy.")
            }
            Section("Support") { Button("Copy Debug Summary") { copySummary() } }
        }
        .formStyle(.grouped)
    }

    private func copySummary() {
        var lines = ["macOS \(ProcessInfo.processInfo.operatingSystemVersionString)", "Accessibility: \(Permission.accessibility), Screen Recording: \(Permission.screen)"]
        lines += NSScreen.screens.map { "Screen: \($0.localizedName) \($0.frame)" }
        // No item names: they could be private.
        lines += controller.state.docks.enumerated().map { "Dock \($0 + 1): \($1.placement) \($1.edge) items=\($1.items.count) widgets=\($1.items.compactMap(\.widget?.kind)) visible=\($1.visible) autohide=\($1.autohide) frame=\(controller.frame(of: $1.id).map { "\($0)" } ?? "hidden")" }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }
}

struct UpdateSection: View {
    @ObservedObject private var updater = Updater.shared
    var body: some View {
        LabeledContent("Version", value: Updater.current)
        HStack {
            Button("Check for Updates") { Task { await updater.check() } }
                .disabled(updater.status == .checking || updater.status == .installing)
            Spacer()
            switch updater.status {
            case .idle: EmptyView()
            case .checking: ProgressView().controlSize(.small)
            case .upToDate: Text("Berth is up to date.").foregroundStyle(.secondary)
            case .available(let version): Text("Berth \(version) is available.")
            case .installing: HStack { ProgressView().controlSize(.small); Text("Installing…").foregroundStyle(.secondary) }
            case .failed(let text): Text(text).foregroundStyle(.red).multilineTextAlignment(.trailing)
            }
        }
        if case .available(let version) = updater.status {
            HStack {
                Button("Install \(version) and Reopen") { Task { await updater.install() } }.buttonStyle(.borderedProminent)
                Button("Release Notes") { updater.openNotes() }
            }
        }
    }
}

struct AppExclusions: View {
    let title: String
    @Binding var paths: [String]
    var body: some View {
        Section(title) {
            ForEach(paths, id: \.self) { path in
                HStack {
                    Image(nsImage: Icons.file(URL(filePath: path))).resizable().frame(width: 20, height: 20)
                    Text(URL(filePath: path).deletingPathExtension().lastPathComponent)
                    Spacer()
                    Button { paths.removeAll { $0 == path } } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).accessibilityLabel("Remove")
                }
            }
            Button("Add App…") {
                let open = NSOpenPanel()
                open.directoryURL = Places.applications
                open.allowedContentTypes = [.application]
                open.allowsMultipleSelection = true
                if open.runModal() == .OK { paths += open.urls.map(\.path).filter { !paths.contains($0) } }
            }
        }
    }
}

struct PreviewSettings: View {
    @Binding var settings: AppSettings
    var body: some View {
        Form {
            Section {
                Toggle("Show window previews when pointing at an app", isOn: Binding(get: { settings.previews }, set: {
                    settings.previews = $0
                    if $0 { if !Permission.screen { Permission.askScreen() }; if !Permission.accessibility { Permission.askAccessibility() } }
                }))
            } footer: { Text("Previews need Screen Recording. The close, minimize and zoom buttons need Accessibility.") }
            Group {
                Section("Timing") {
                    NumberSlider("Wait before showing", $settings.previewDelay, 0...2, step: 0.1, unit: " s")
                    NumberSlider("Wait before hiding", $settings.previewHideDelay, 0.1...2, step: 0.1, unit: " s")
                }
                Section("Layout") {
                    NumberSlider("Preview width", $settings.previewWidth, 120...400, step: 10, unit: " pt")
                    NumberSlider("Most columns", $settings.previewColumns, 1...8)
                    Toggle("Show window titles", isOn: $settings.previewTitles)
                    Toggle("Always use a compact list", isOn: $settings.forceCompact)
                    if !settings.forceCompact { NumberSlider("Use the list above", $settings.compactThreshold, 2...20, unit: " wins") }
                }
                Section("Windows") {
                    ChoicePicker("Sort by", $settings.previewSort)
                    Toggle("Include minimized and hidden windows", isOn: $settings.previewMinimized)
                }
                AppExclusions(title: "Never preview", paths: $settings.previewExcluded)
            }
            .disabled(!settings.previews)
        }
        .formStyle(.grouped)
    }
}

struct BadgeSettings: View {
    @Binding var settings: AppSettings
    var body: some View {
        Form {
            Section {
                Toggle("Show notification badges", isOn: Binding(get: { settings.badges }, set: { settings.badges = $0; if $0, !Permission.accessibility { Permission.askAccessibility() } }))
                Toggle("Show full numbers above 99", isOn: $settings.fullBadgeCount).disabled(!settings.badges)
            } footer: { Text("Berth reads badge numbers from the macOS Dock, so an app’s badge appears only while the app is in that Dock. This needs Accessibility.") }
            AppExclusions(title: "No badge for", paths: $settings.badgeExcluded).disabled(!settings.badges)
        }
        .formStyle(.grouped)
    }
}

struct ScreenSettings: View {
    @EnvironmentObject var controller: DockController
    var body: some View {
        let connected = Set(NSScreen.screens.compactMap { $0.identity?.id })
        Form {
            Section("Known screens") {
                ForEach(controller.state.knownScreens) { screen in
                    let docks = controller.state.docks.filter { $0.screens.contains { $0.id == screen.id } }.map(\.name)
                    HStack {
                        VStack(alignment: .leading) {
                            Text(screen.name)
                            Text((connected.contains(screen.id) ? "Connected" : "Not connected") + (docks.isEmpty ? "" : " · " + docks.joined(separator: ", "))).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Forget") { controller.forget(screen) }.disabled(connected.contains(screen.id))
                    }
                }
            }
            Section { Button("Bring All Docks to the Main Screen") {
                for index in controller.state.docks.indices {
                    controller.state.docks[index].screens = []
                    controller.state.docks[index].origin = nil
                    controller.state.docks[index].visible = true
                }
            } } footer: { Text("Use this if a dock is stuck somewhere you can’t reach.") }
        }
        .formStyle(.grouped)
    }
}

struct PermissionSettings: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            Form {
                row("Accessibility", "Badges, window controls, the macOS Dock mirror and keeping windows clear.", Permission.accessibility, Permission.askAccessibility)
                row("Screen Recording", "Pictures in window previews. Nothing is saved or sent.", Permission.screen, Permission.askScreen)
                row("Full Disk Access", "Listing and counting what is in the Trash.", TrashFiles.list() != nil) { Permission.open("Privacy_AllFiles") }
                row("Finder automation", "Emptying the Trash. macOS asks the first time you do it.", nil) { Permission.open("Privacy_Automation") }
            }
            .formStyle(.grouped)
        }
    }
    private func row(_ name: String, _ why: String, _ granted: Bool?, _ ask: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading) { Text(name); Text(why).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            if granted == true { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) } else { Button(granted == nil ? "Open Settings" : "Allow…", action: ask) }
        }
    }
}

struct IconLibrary: View {
    @EnvironmentObject var controller: DockController
    let select: ((String) -> Void)?
    @State private var icons = Icons.all()
    @State private var address = ""
    @State private var loading = false

    var body: some View {
        VStack(alignment: .leading) {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72))]) {
                    ForEach(icons, id: \.self) { name in
                        Button { select?(name) } label: { Image(nsImage: Icons.custom(name) ?? NSImage()).resizable().frame(width: 56, height: 56) }
                            .buttonStyle(.plain).accessibilityLabel(name)
                            .contextMenu { Button("Move to Trash") { remove(name) } }
                    }
                }
            }
            .overlay { if icons.isEmpty { ContentUnavailableView("No Icons Yet", systemImage: "photo", description: Text("Import a picture or paste its web address.")) } }
            HStack {
                Button("Import…") { pick() }
                TextField("Image address", text: $address).textFieldStyle(.roundedBorder).onSubmit(download)
                Button("Download", action: download).disabled(address.isEmpty || loading)
            }
        }
        .padding()
        .onDrop(of: [.fileURL], isTargeted: nil) { Drop.load($0) { add($0.filter(\.isFileURL)) } }
    }

    private func pick() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.image]
        open.allowsMultipleSelection = true
        if open.runModal() == .OK { add(open.urls) }
    }
    private func add(_ files: [URL]) {
        for file in files { do { try Icons.add(Data(contentsOf: file), name: file.deletingPathExtension().lastPathComponent) } catch { controller.report(error) } }
        icons = Icons.all()
    }
    private func download() {
        loading = true
        Task {
            do { _ = try await Icons.download(address); address = "" } catch { controller.report(error) }
            icons = Icons.all()
            loading = false
        }
    }
    private func remove(_ name: String) {
        do { try FileManager.default.trashItem(at: Icons.folder.appending(path: name), resultingItemURL: nil) } catch { controller.report(error) }
        icons = Icons.all()
    }
}

struct ItemSettings: View {
    @EnvironmentObject var controller: DockController
    let dockID: UUID
    let itemID: UUID
    @State private var choosingIcon = false

    var body: some View {
        if let item = controller.dock(dockID)?.items.first(where: { $0.id == itemID }) {
            let value = Binding(get: { controller.dock(dockID)?.items.first { $0.id == itemID } ?? item }, set: { new in controller.updateItem(itemID, in: dockID) { $0 = new } })
            Form {
                if item.widget != nil {
                    WidgetSettings(itemID: itemID, config: Binding(get: { value.wrappedValue.widget ?? WidgetConfig(kind: "") }, set: { value.wrappedValue.widget = $0 }))
                }
                if showsAppearance(item) {
                    Section("Appearance") {
                        TextField("Name", text: value.customName, prompt: Text(item.url?.deletingPathExtension().lastPathComponent ?? item.title))
                        Toggle("Show name under icon", isOn: value.showName)
                        if item.url != nil { Toggle("Hide file extension", isOn: value.hideExtension) }
                        TintSetting(value: value.tint)
                        LabeledContent("Icon") {
                            if let image = Icons.custom(item.icon) { Image(nsImage: image).resizable().frame(width: 24, height: 24) }
                            Button("Choose…") { choosingIcon = true }
                            if !item.icon.isEmpty { Button("Use Original") { value.wrappedValue.icon = "" } }
                        }
                    }
                }
                if let url = item.url, url.hasDirectoryPath, url.pathExtension != "app" {
                    Section("Folder") { ChoicePicker("Click opens", value.folderView) }
                }
            }
            .formStyle(.grouped)
            .sheet(isPresented: $choosingIcon) {
                VStack {
                    IconLibrary { value.wrappedValue.icon = $0; choosingIcon = false }
                    Button("Cancel") { choosingIcon = false }.keyboardShortcut(.cancelAction).padding(.bottom)
                }
                .frame(width: 440, height: 400)
            }
        } else { ContentUnavailableView("This item was removed", systemImage: "questionmark") }
    }

    private func showsAppearance(_ item: DockItem) -> Bool {
        guard let kind = item.widget?.type else { return item.widget == nil }
        return [.link, .finder, .trash, .folderStack, .shelf].contains(kind)
    }
}

struct WidgetSettings: View {
    @EnvironmentObject var controller: DockController
    let itemID: UUID
    @Binding var config: WidgetConfig
    @State private var key = ""
    @State private var hasKey = false

    var body: some View {
        Section(config.type?.title ?? "Unknown widget") {
            switch config.type {
            case .clock:
                Toggle("24-hour time", isOn: $config.use24Hour)
                Toggle("Show seconds", isOn: $config.showSeconds)
                Toggle("Show date", isOn: $config.showDate)
                if config.showDate { TextField("Date format", text: $config.dateFormat, prompt: Text("EEE d MMM")) }
                Picker("Time zone", selection: $config.timeZone) {
                    Text("This Mac").tag("")
                    ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0).tag($0) }
                }
                ChoicePicker("Click", $config.clockClick)
            case .spacer: NumberSlider("Width", $config.length, 0.1...3, step: 0.1, unit: "× icon")
            case .divider:
                NumberSlider("Length", $config.length, 0.2...1, step: 0.1, unit: "× icon")
                NumberSlider("Thickness", $config.thickness, 1...8, unit: " pt")
                ColorSetting("Color", $config.color)
            case .link:
                TextField("Address", text: $config.link, prompt: Text("example.com"))
                if !config.link.isEmpty, Link.url(config.link) == nil { Text("Enter a web address that starts with http or https.").foregroundStyle(.orange) }
                TextField("Symbol, emoji or letters", text: $config.symbol, prompt: Text("globe"))
                Button("Use the Site’s Icon") { fetchIcon() }.disabled(Link.url(config.link) == nil)
            case .finder:
                folderList(single: true)
                Toggle("Always open a new window", isOn: $config.alwaysNewWindow)
            case .folderStack: folderList(single: false)
            case .trash: Toggle("Show item count", isOn: $config.showCount)
            case .shelf:
                Toggle("Keep copies of dropped files", isOn: $config.copyFiles)
                Toggle("Keep items after quitting", isOn: $config.keepAfterQuit)
            case .publicIP:
                NumberSlider("Refresh every", $config.refreshMinutes, 1...120, unit: " min")
                Text("Your address is looked up at api.ipify.org.").font(.caption).foregroundStyle(.secondary)
            case .stripe:
                SecureField("Restricted key", text: $key, prompt: Text(hasKey ? "Saved in Keychain" : "rk_live_…"))
                HStack {
                    Button("Save Key") { saveKey() }.disabled(!Stripe.isRestrictedKey(key))
                    if hasKey { Button("Remove Key") { Keychain.delete(itemID.uuidString); hasKey = false; NotificationCenter.default.post(name: .stripeKeyChanged, object: nil) } }
                }
                Text("Create a restricted key in Stripe with only “Balance: Read”. It is kept in your Keychain and sent only to Stripe.").font(.caption).foregroundStyle(.secondary)
                NumberSlider("Refresh every", $config.refreshMinutes, 1...120, unit: " min")
            case .pet:
                TextField("Name", text: $config.petName)
                Toggle("Needs food and play", isOn: $config.petStats)
            case .liveDock:
                ChoicePicker("Show", $config.liveMode)
                ChoicePicker("Clicking a running app", $config.click)
            case .spaceApps:
                Toggle("Include minimized apps, dimmed", isOn: $config.includeMinimized)
                ChoicePicker("Clicking a running app", $config.click)
            case .appGroup:
                ForEach(config.apps, id: \.self) { app in
                    HStack {
                        Image(nsImage: Icons.file(app)).resizable().frame(width: 20, height: 20)
                        Text(app.deletingPathExtension().lastPathComponent)
                        Spacer()
                        Button { config.apps.removeAll { $0 == app } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.plain).accessibilityLabel("Remove \(app.deletingPathExtension().lastPathComponent)")
                    }
                }
                Button("Add Apps…") { config.apps += AppName.chooseURLs().filter { !config.apps.contains($0) } }
                Toggle("Hide other apps when opening the group", isOn: $config.hideOthers)
            case .nowPlaying:
                Toggle("Show every app playing sound", isOn: $config.allSources)
                Text("Adds browsers, video and other apps while they play sound. Song names are shown for Music and Spotify only; click another app to bring it forward.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Shows what Music, Spotify or YouTube Music (in Chrome, Brave, Edge, Vivaldi or Safari) is playing. Click to play or pause; right-click for the next or previous track. macOS asks once for permission to control each app.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("For YouTube Music song names and buttons, allow JavaScript from Apple Events in your browser: in Chrome or Brave, View › Developer; in Safari, turn on the Develop menu in Settings › Advanced, then Develop. Without it Berth shows the tab’s title and uses the media keys, which need Accessibility.")
                    .font(.caption).foregroundStyle(.secondary)
            case .systemStats:
                ChoicePicker("Show", $config.stat)
                NumberSlider("Update every", $config.statSeconds, 1...30, unit: " s")
                Text("Figures are read only while the widget is on screen.").font(.caption).foregroundStyle(.secondary)
            case .privacy:
                Text("The camera turns green while any app uses it; macOS doesn’t say which. The microphone turns orange and shows the apps recording. Needs macOS 14.2 or later for the microphone.")
                    .font(.caption).foregroundStyle(.secondary)
            case .clipboard:
                NumberSlider("Remember", $config.historySize, 5...100, unit: " items")
                Toggle("Put new screenshots on the clipboard", isOn: $config.screenshots)
                Text("Kept in memory only and cleared when Berth quits. Passwords and other copies that apps mark as private are never kept.")
                    .font(.caption).foregroundStyle(.secondary)
            case .weather:
                PlacePicker(config: $config)
                Toggle("Fahrenheit", isOn: $config.fahrenheit)
                NumberSlider("Refresh every", $config.refreshMinutes, 10...120, unit: " min")
                Text("Forecasts come from Open-Meteo.com. Only the city’s coordinates are sent.").font(.caption).foregroundStyle(.secondary)
            case nil: Text("This widget was made by a newer version of Berth. It is kept but can’t be shown.")
            }
        }
        .onAppear { if config.type == .stripe { hasKey = Keychain.read(itemID.uuidString) != nil } }
        if config.type == .liveDock || config.type == .spaceApps { AppExclusions(title: "Hidden apps", paths: $config.excluded) }
    }

    @ViewBuilder private func folderList(single: Bool) -> some View {
        ForEach(config.folders, id: \.self) { folder in
            HStack {
                Text(folder.lastPathComponent)
                Spacer()
                Button { config.folders.removeAll { $0 == folder } } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).accessibilityLabel("Remove \(folder.lastPathComponent)")
            }
        }
        Button(single ? "Choose Folder…" : "Add Folders…") {
            let open = NSOpenPanel()
            open.canChooseDirectories = true
            open.canChooseFiles = false
            open.allowsMultipleSelection = !single
            guard open.runModal() == .OK else { return }
            config.folders = single ? open.urls : config.folders + open.urls.filter { !config.folders.contains($0) }
        }
    }

    private func saveKey() {
        do { try Keychain.save(key, itemID.uuidString); key = ""; hasKey = true; NotificationCenter.default.post(name: .stripeKeyChanged, object: nil) }
        catch { controller.report(error) }
    }

    /// The site's home address, without the page path or query.
    private static func siteRoot(_ site: URL) -> URL? {
        var parts = URLComponents()
        parts.scheme = site.scheme
        parts.host = site.host()
        parts.port = site.port
        return parts.url
    }

    private func fetchIcon() {
        guard let site = Link.url(config.link), let dock = controller.state.docks.first(where: { $0.items.contains { $0.id == itemID } })?.id,
              let root = Self.siteRoot(site) else { return }
        Task {
            // Most sites have one of these; the first is larger.
            for name in ["apple-touch-icon.png", "favicon.ico"] {
                if let icon = try? await Icons.download(root.appending(path: name).absoluteString) {
                    controller.updateItem(itemID, in: dock) { $0.icon = icon }
                    return
                }
            }
            controller.report(NSError(domain: "Berth", code: 3, userInfo: [NSLocalizedDescriptionKey: "That site has no icon Berth can use."]))
        }
    }
}

struct WelcomeView: View {
    @EnvironmentObject var controller: DockController
    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
            Text("Welcome to Berth").font(.largeTitle.bold())
            VStack(alignment: .leading, spacing: 12) {
                Label("Make as many docks as you like, on any screen", systemImage: "dock.rectangle")
                Label("Drop in apps, files, folders and web addresses", systemImage: "square.and.arrow.down")
                Label("Right-click a dock to add widgets or change it", systemImage: "cursorarrow.click.2")
                Label("Berth asks for a permission only when a feature needs it", systemImage: "lock.shield")
            }
            Button("Create My First Dock") {
                let id = controller.addDock()
                Screens.close("welcome")
                Screens.manager(select: id)
            }
            .controlSize(.large).keyboardShortcut(.defaultAction)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Finds a city by name with Open-Meteo, so no location permission is needed.
struct PlacePicker: View {
    @Binding var config: WidgetConfig
    @State private var search = ""
    @State private var results: [Weather.Place] = []
    @State private var problem: String?

    var body: some View {
        LabeledContent("City") { Text(config.place.isEmpty ? "None" : config.place) }
        HStack {
            TextField("Search for a city", text: $search).onSubmit { Task { await find() } }
            Button("Find") { Task { await find() } }.disabled(search.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        if let problem { Text(problem).foregroundStyle(.orange) }
        ForEach(results, id: \.self) { place in
            Button(place.label) {
                config.place = place.name
                config.latitude = place.latitude
                config.longitude = place.longitude
                results = []
                search = ""
            }
        }
    }

    private func find() async {
        problem = nil
        do {
            guard let base = Services.url("PlaceSearch") else { throw URLError(.badURL) }
            let (data, _) = try await URLSession(configuration: .ephemeral).data(from: Weather.searchURL(base: base, name: search.trimmingCharacters(in: .whitespaces)))
            results = try JSONDecoder().decode(Weather.Places.self, from: data).results ?? []
            if results.isEmpty { problem = "No city found with that name." }
        } catch { problem = "Couldn’t search. Check your internet connection." }
    }
}
