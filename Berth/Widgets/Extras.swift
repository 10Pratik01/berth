import QuickLookThumbnailing
import UniformTypeIdentifiers
import AppKit
import SwiftUI

enum AppGroupLauncher {
    @MainActor static func open(_ config: WidgetConfig) {
        if config.hideOthers {
            let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
            let hide = Set(AppGroup.others(running.compactMap(\.bundleURL), group: config.apps).map(\.standardizedFileURL.path))
            for app in running where app.bundleURL.map({ hide.contains($0.standardizedFileURL.path) }) == true { app.hide() }
        }
        config.apps.forEach(Launcher.open)
    }

    @MainActor static func quit(_ config: WidgetConfig) {
        for url in config.apps { LiveState.shared.app(at: url)?.terminate() }
    }
}

/// Up to four of the group's icons in a square.
struct AppGroupIcon: View {
    let apps: [URL]
    let size: Double

    var body: some View {
        if apps.isEmpty {
            Image(systemName: "square.grid.2x2").font(.system(size: size * 0.5)).frame(width: size, height: size)
        } else if apps.count == 1 {
            Image(nsImage: Icons.file(apps[0])).resizable().frame(width: size, height: size)
        } else {
            let cell = size * 0.42
            Grid(horizontalSpacing: size * 0.04, verticalSpacing: size * 0.04) {
                ForEach(0..<2, id: \.self) { row in
                    GridRow {
                        ForEach(0..<2, id: \.self) { column in
                            let index = row * 2 + column
                            if index < apps.count { Image(nsImage: Icons.file(apps[index])).resizable().frame(width: cell, height: cell) }
                            else { Color.clear.frame(width: cell, height: cell) }
                        }
                    }
                }
            }
            .padding(size * 0.05)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: size * 0.22))
            .frame(width: size, height: size)
        }
    }
}

struct NowPlayingWidget: View {
    @ObservedObject var now = NowPlaying.shared
    @ObservedObject var sources = AudioSources.shared
    let size: Double
    let vertical: Bool
    let allSources: Bool

    var body: some View {
        // The player whose song is shown already has its own icon.
        let others = allSources ? sources.apps.filter { $0.bundleIdentifier != now.track?.player } : []
        let stack = vertical ? AnyLayout(VStackLayout(spacing: size * 0.16)) : AnyLayout(HStackLayout(spacing: size * 0.16))
        stack {
            if now.track != nil || others.isEmpty { song }
            ForEach(others, id: \.processIdentifier) { app in
                Button { app.activate() } label: {
                    Image(nsImage: app.icon ?? NSImage()).resizable().frame(width: size * 0.8, height: size * 0.8)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "speaker.wave.2.circle.fill").font(.system(size: size * 0.32)).foregroundStyle(.white, .black.opacity(0.6))
                        }
                        .frame(width: size, height: size)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(app.localizedName ?? "An app") is playing sound. Click to show it.")
                .accessibilityLabel("\(app.localizedName ?? "An app") is playing sound")
            }
        }
    }

    @ViewBuilder private var song: some View {
        let track = now.track
        let player = NSWorkspace.shared.urlForApplication(withBundleIdentifier: track?.player ?? "com.apple.Music")
        Button {
            if track == nil { if let player { Launcher.open(player) } } else { now.send(.playPause) }
        } label: {
            HStack(spacing: size * 0.16) {
                Group {
                    if let player { Image(nsImage: Icons.file(player)).resizable() } else { Image(systemName: "music.note").resizable().scaledToFit() }
                }
                .frame(width: size * 0.8, height: size * 0.8)
                .overlay(alignment: .bottomTrailing) {
                    if let track {
                        Image(systemName: track.playing ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: size * 0.32)).foregroundStyle(.white, .black.opacity(0.6))
                    }
                }
                if let track, !vertical {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title).font(.system(size: size * 0.24, weight: .semibold)).lineLimit(1)
                        Text(track.artist).font(.system(size: size * 0.2)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(width: size * 2.6, alignment: .leading)
                }
            }
            .frame(height: size)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(track.map { "\($0.title) — \($0.artist)" } ?? "Nothing playing. Click to open Music.")
        .accessibilityLabel(track.map { "\($0.playing ? "Playing" : "Paused"): \($0.title) by \($0.artist)" } ?? "Nothing playing")
        .accessibilityHint(track == nil ? "Opens Music" : "Plays or pauses")
    }
}

struct StatsWidget: View {
    @ObservedObject var stats = SystemStats.shared
    let config: WidgetConfig
    let size: Double

    var body: some View {
        let reading = stats.readings[config.stat]
        Group {
            if config.stat == .network {
                Text(reading?.text ?? "↓ —\n↑ —")
                    .font(.system(size: size * 0.2, weight: .medium).monospacedDigit())
                    .multilineTextAlignment(.leading)
                    .frame(width: size * 1.7, height: size, alignment: .leading)
            } else {
                ZStack {
                    Circle().stroke(.primary.opacity(0.15), lineWidth: size * 0.08)
                    Circle().trim(from: 0, to: reading?.value ?? 0)
                        .stroke(color(reading?.value ?? 0), style: StrokeStyle(lineWidth: size * 0.08, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Image(systemName: symbol).font(.system(size: size * 0.18))
                        Text(reading?.text ?? "—").font(.system(size: size * (config.stat == .disk ? 0.15 : 0.2), weight: .semibold).monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.5)
                    }
                    .padding(size * 0.1)
                }
                .padding(size * 0.08)
                .frame(width: size, height: size)
            }
        }
        .background(StatWatcher(stat: config.stat, seconds: config.statSeconds))
        .help(reading?.detail ?? config.stat.label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading?.detail ?? config.stat.label)
    }

    private var symbol: String {
        switch config.stat {
        case .processor: "cpu"
        case .memory: "memorychip"
        case .battery: "battery.75percent"
        case .network: "network"
        case .disk: "internaldrive"
        }
    }

    /// A low battery is the worrying end; for everything else it is a high reading.
    private func color(_ value: Double) -> Color {
        let level = config.stat == .battery ? 1 - value : value
        if level > 0.85 { return .red }
        return level > 0.6 ? .orange : .green
    }
}

/// Lights up while a camera is on or an app is recording from a microphone, and shows which apps are recording.
struct PrivacyWidget: View {
    @ObservedObject var camera = Camera.shared
    @ObservedObject var audio = AudioSources.shared
    let size: Double
    let vertical: Bool

    var body: some View {
        let recording = audio.recording
        let stack = vertical ? AnyLayout(VStackLayout(spacing: size * 0.1)) : AnyLayout(HStackLayout(spacing: size * 0.1))
        Button { recording.first?.activate() } label: {
            stack {
                Image(systemName: camera.inUse ? "video.fill" : "video.slash")
                    .foregroundStyle(camera.inUse ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                Image(systemName: recording.isEmpty ? "mic.slash" : "mic.fill")
                    .foregroundStyle(recording.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                ForEach(recording.prefix(3), id: \.processIdentifier) { app in
                    Image(nsImage: app.icon ?? NSImage()).resizable().frame(width: size * 0.45, height: size * 0.45)
                }
            }
            .font(.system(size: size * 0.32))
            .frame(minWidth: size, minHeight: size)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(summary(recording))
        .accessibilityLabel(summary(recording))
    }

    private func summary(_ recording: [NSRunningApplication]) -> String {
        let camera = camera.inUse ? "Camera on" : "Camera off"
        let mic = recording.isEmpty ? "microphone off" : "microphone used by " + recording.compactMap(\.localizedName).joined(separator: ", ")
        return "\(camera), \(mic)"
    }
}

struct ClipboardPopup: View {
    @ObservedObject var clipboard = Clipboard.shared
    @State private var search = ""

    var body: some View {
        let shown = clipboard.clips.filter { clip in
            search.isEmpty || (clip.text ?? clip.files.map(\.lastPathComponent).joined(separator: " ")).localizedCaseInsensitiveContains(search)
        }
        VStack(alignment: .leading) {
            HStack {
                TextField("Search", text: $search).textFieldStyle(.roundedBorder)
                Button("Clear") { clipboard.clear() }.disabled(clipboard.clips.isEmpty)
            }
            if shown.isEmpty {
                Text(clipboard.clips.isEmpty ? "Things you copy appear here. Passwords are never kept." : "Nothing matches.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
            } else {
                List(shown, id: \.self) { clip in
                    Button { clipboard.copy(clip); Popup.shared.close() } label: { row(clip) }
                        .buttonStyle(.plain)
                        .onDrag { clip.text.map { NSItemProvider(object: $0 as NSString) } ?? NSItemProvider(object: clip.files[0] as NSURL) }
                        .contextMenu { Button("Remove from History") { clipboard.remove(clip) } }
                        .help("Click to copy, or drag it out")
                }
                .frame(height: 280)
            }
        }
        .frame(width: 380)
    }

    @ViewBuilder private func row(_ clip: Clip) -> some View {
        HStack {
            if let text = clip.text {
                Image(systemName: "text.alignleft").foregroundStyle(.secondary)
                Text(text.trimmingCharacters(in: .whitespacesAndNewlines)).lineLimit(2)
            } else {
                Thumbnail(url: clip.files[0])
                Text(clip.files.count == 1 ? clip.files[0].lastPathComponent : "\(clip.files[0].lastPathComponent) and \(clip.files.count - 1) more").lineLimit(1)
            }
            Spacer()
        }
        .contentShape(Rectangle())
        .accessibilityLabel(clip.text ?? clip.files.map(\.lastPathComponent).joined(separator: ", "))
    }
}

/// A picture's own preview, or the file's icon while that loads or for other files.
private struct Thumbnail: View {
    let url: URL
    @State private var image: NSImage?
    private var isPicture: Bool { UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true }

    var body: some View {
        Image(nsImage: image ?? Icons.file(url)).resizable().aspectRatio(contentMode: .fit)
            .frame(width: isPicture ? 48 : 20, height: isPicture ? 32 : 20)
            .task(id: url) {
                guard isPicture else { return }
                let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 96, height: 64), scale: 2, representationTypes: .thumbnail)
                image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
            }
    }
}

/// Forecasts shared by the weather widgets and their pop-ups.
@MainActor
final class WeatherStore: ObservableObject {
    static let shared = WeatherStore()
    @Published private(set) var forecasts: [String: Weather.Forecast] = [:]
    @Published private(set) var failed: Set<String> = []

    static func key(_ config: WidgetConfig) -> String { "\(config.latitude),\(config.longitude),\(config.fahrenheit)" }

    func load(_ config: WidgetConfig) async {
        let key = Self.key(config)
        do {
            guard let base = Services.url("Forecast") else { throw URLError(.badURL) }
            let url = Weather.forecastURL(base: base, latitude: config.latitude, longitude: config.longitude, fahrenheit: config.fahrenheit)
            let (data, response) = try await URLSession(configuration: .ephemeral).data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            forecasts[key] = try JSONDecoder().decode(Weather.Forecast.self, from: data)
            failed.remove(key)
        } catch {
            // A load cut short because the widget went away is not a failure.
            if !error.isCancellation { failed.insert(key) }
        }
    }
}

struct WeatherWidget: View {
    @ObservedObject var store = WeatherStore.shared
    let config: WidgetConfig
    let size: Double
    let open: () -> Void

    var body: some View {
        let forecast = store.forecasts[WeatherStore.key(config)]
        Button(action: open) {
            VStack(spacing: 1) {
                if config.place.isEmpty {
                    Image(systemName: "cloud.sun").font(.system(size: size * 0.4))
                    Text("Set city").font(.system(size: size * 0.18))
                } else if let now = forecast?.current {
                    Image(systemName: Weather.symbol(now.weather_code, day: now.is_day == 1)).symbolRenderingMode(.multicolor).font(.system(size: size * 0.4))
                    Text(Weather.degrees(now.temperature_2m)).font(.system(size: size * 0.24, weight: .medium)).monospacedDigit()
                } else {
                    Image(systemName: "cloud").font(.system(size: size * 0.4)).foregroundStyle(.secondary)
                    Text(store.failed.contains(WeatherStore.key(config)) ? "Offline" : "…").font(.system(size: size * 0.18)).foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: size, minHeight: size)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(forecast.map { "\(config.place): \(Weather.describe($0.current.weather_code)), \(Weather.degrees($0.current.temperature_2m))" } ?? "Weather")
        .accessibilityLabel(forecast.map { "Weather in \(config.place): \(Weather.describe($0.current.weather_code)), \(Weather.degrees($0.current.temperature_2m))" } ?? "Weather")
        .task(id: "\(WeatherStore.key(config))-\(config.refreshMinutes)-\(config.place)") {
            guard !config.place.isEmpty else { return }
            while !Task.isCancelled {
                await store.load(config)
                try? await Task.sleep(for: .seconds(max(config.refreshMinutes, 10) * 60))
            }
        }
    }
}

struct WeatherPopup: View {
    @ObservedObject var store = WeatherStore.shared
    let config: WidgetConfig
    let settings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let forecast = store.forecasts[WeatherStore.key(config)] {
                HStack {
                    Image(systemName: Weather.symbol(forecast.current.weather_code, day: forecast.current.is_day == 1)).symbolRenderingMode(.multicolor).font(.largeTitle)
                    VStack(alignment: .leading) {
                        Text(config.place).font(.headline)
                        Text("\(Weather.describe(forecast.current.weather_code)), \(Weather.degrees(forecast.current.temperature_2m))").foregroundStyle(.secondary)
                    }
                }
                Divider()
                ForEach(forecast.daily.time.indices, id: \.self) { index in
                    let days = forecast.daily
                    HStack {
                        Text(day(days.time[index], index)).frame(width: 90, alignment: .leading)
                        Image(systemName: Weather.symbol(days.weather_code[safe: index] ?? -1)).symbolRenderingMode(.multicolor).frame(width: 30)
                        Spacer()
                        Text("\(Weather.degrees(days.temperature_2m_min[safe: index] ?? 0)) / \(Weather.degrees(days.temperature_2m_max[safe: index] ?? 0))").monospacedDigit()
                    }
                }
                Text("Weather data by Open-Meteo.com").font(.caption2).foregroundStyle(.tertiary)
            } else {
                Text(config.place.isEmpty ? "Choose a city in the widget’s settings." : "Weather isn’t available right now.").foregroundStyle(.secondary)
            }
            Button("Weather Settings…") { Popup.shared.close(); settings() }
        }
        .padding(4)
        .frame(width: 280)
    }

    private func day(_ text: String, _ index: Int) -> String {
        if index == 0 { return "Today" }
        let parser = DateFormatter()
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: text) else { return text }
        return date.formatted(.dateTime.weekday(.wide))
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
