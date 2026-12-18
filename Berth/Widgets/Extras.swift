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
            if track == nil { if let player { Launcher.open(player) } } else { now.send("playpause") }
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
        return level > 0.85 ? .red : level > 0.6 ? .orange : .green
    }
}
