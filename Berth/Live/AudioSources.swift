import AppKit
import CoreAudio

/// Apps sending sound to the speakers right now, browsers included. macOS reports changes, so nothing is polled.
/// Needs macOS 14.2; on older versions the list stays empty.
@MainActor
final class AudioSources: ObservableObject {
    static let shared = AudioSources()
    @Published private(set) var apps: [NSRunningApplication] = []
    private var watched: Set<AudioObjectID> = []
    private var active = false

    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    /// Browsers play sound from helper processes; this finds the app they belong to.
    private static let responsible: Responsible? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        .map { unsafeBitCast($0, to: Responsible.self) }

    private let listener: AudioObjectPropertyListenerBlock = { _, _ in MainActor.assumeIsolated { AudioSources.shared.refresh() } }

    func watch(_ needed: Bool) {
        guard #available(macOS 14.2, *), needed != active else { return }
        active = needed
        if needed {
            listen(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
            refresh()
        } else {
            unlisten(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
            if #available(macOS 14.2, *) { watched.forEach { unlisten($0, kAudioProcessPropertyIsRunning) } }
            watched = []
            apps = []
        }
    }

    private func refresh() {
        guard #available(macOS 14.2, *), active else { return }
        let objects = Self.read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList, [AudioObjectID]())
        // macOS announces "running" changes but not "running output" ones; output is read again on each.
        for object in objects where !watched.contains(object) { listen(object, kAudioProcessPropertyIsRunning) }
        watched = Set(objects)
        var found: [NSRunningApplication] = []
        for object in objects where Self.read(object, kAudioProcessPropertyIsRunningOutput, UInt32(0)) != 0 {
            let pid = Self.read(object, kAudioProcessPropertyPID, pid_t(0))
            let owner = Self.responsible?(pid) ?? pid
            guard owner != getpid(), let app = NSRunningApplication(processIdentifier: owner), app.activationPolicy == .regular,
                  !found.contains(where: { $0.processIdentifier == owner }) else { continue }
            found.append(app)
        }
        if found.map(\.processIdentifier) != apps.map(\.processIdentifier) { apps = found }
    }

    private func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
    private func listen(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) {
        var where_ = address(selector)
        AudioObjectAddPropertyListenerBlock(object, &where_, .main, listener)
    }
    private func unlisten(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) {
        var where_ = address(selector)
        AudioObjectRemovePropertyListenerBlock(object, &where_, .main, listener)
    }

    private static func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ empty: T) -> T {
        var where_ = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = empty
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &where_, 0, nil, &size, &value) == noErr ? value : empty
    }

    private static func read(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ empty: [AudioObjectID]) -> [AudioObjectID] {
        var where_ = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &where_, 0, nil, &size) == noErr, size > 0 else { return empty }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(object, &where_, 0, nil, &size, &list) == noErr ? list : empty
    }
}
