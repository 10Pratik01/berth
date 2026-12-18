import AppKit
import Carbon.HIToolbox
import ServiceManagement

extension NSScreen {
    var identity: ScreenID? {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return nil }
        return ScreenID(id: CFUUIDCreateString(nil, uuid) as String, name: localizedName,
                        vendor: CGDisplayVendorNumber(number), model: CGDisplayModelNumber(number), serial: CGDisplaySerialNumber(number))
    }
    static var primaryHeight: CGFloat { screens.first?.frame.height ?? 0 }
}

/// System-wide shortcuts. Carbon is still the only public API for these that needs no permission.
@MainActor
final class Hotkeys {
    static let shared = Hotkeys()
    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var installed = false

    /// Returns the labels of shortcuts another app already owns.
    func register(_ keys: [(Hotkey, () -> Void)]) -> [String] {
        install()
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        actions = [:]
        var rejected: [String] = []
        for (index, entry) in keys.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x4252_5448, id: UInt32(index + 1))
            if RegisterEventHotKey(entry.0.keyCode, entry.0.modifiers, id, GetEventDispatcherTarget(), 0, &ref) == noErr, let ref {
                refs.append(ref)
                actions[id.id] = entry.1
            } else {
                rejected.append(entry.0.label)
            }
        }
        return rejected
    }

    private func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let number = id.id
            MainActor.assumeIsolated { Hotkeys.shared.actions[number]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

@MainActor
enum NativeDock {
    private static let domain = "com.apple.dock" as CFString
    static let prefs = NativeDockPrefs(
        defaults: .standard,
        read: { CFPreferencesCopyAppValue($0 as CFString, domain) },
        write: { CFPreferencesSetAppValue($0 as CFString, $1 as CFPropertyList?, domain) })

    static func apply(hidden: Bool) {
        guard hidden ? prefs.hide() : prefs.restore() else { return }
        CFPreferencesAppSynchronize(domain)
        UserDefaults.standard.synchronize()
        // The Dock only reads these at launch; launchd starts it again straight away.
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.forceTerminate()
    }
}

enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ on: Bool) throws { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
}
