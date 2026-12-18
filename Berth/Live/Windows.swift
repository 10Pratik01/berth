import AppKit
import ApplicationServices
import ScreenCaptureKit

enum Permission {
    static var accessibility: Bool { AXIsProcessTrusted() }
    static var screen: Bool { CGPreflightScreenCaptureAccess() }
    static func askAccessibility() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }
    static func askScreen() { if !CGRequestScreenCaptureAccess() { open("Privacy_ScreenCapture") } }
    static func open(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}

/// Thin wrapper over an accessibility element.
struct AX {
    let element: AXUIElement

    static func app(_ pid: pid_t) -> AX {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.5)
        return AX(element: element)
    }

    func value<T>(_ name: String) -> T? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result as? T
    }
    func children(_ name: String = kAXChildrenAttribute) -> [AX] {
        let list: [AXUIElement]? = value(name)
        return (list ?? []).map(AX.init)
    }
    func child(_ name: String) -> AX? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success,
              let result, CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        return AX(element: result as! AXUIElement)
    }
    func set(_ name: String, _ value: CFTypeRef) { AXUIElementSetAttributeValue(element, name as CFString, value) }
    func press(_ button: String) { if let child = child(button) { AXUIElementPerformAction(child.element, kAXPressAction as CFString) } }
    func raise() { AXUIElementPerformAction(element, kAXRaiseAction as CFString) }

    var title: String { value(kAXTitleAttribute) ?? "" }
    var minimized: Bool { value(kAXMinimizedAttribute) ?? false }
    var fullscreen: Bool { value("AXFullScreen") ?? false }
    var isStandardWindow: Bool { (value(kAXSubroleAttribute) as String?) == kAXStandardWindowSubrole }
    var windows: [AX] { children(kAXWindowsAttribute).filter(\.isStandardWindow) }

    /// Top-left origin.
    var frame: CGRect? {
        get {
            var origin = CGPoint.zero
            var size = CGSize.zero
            guard let p: AXValue = value(kAXPositionAttribute), let s: AXValue = value(kAXSizeAttribute),
                  AXValueGetValue(p, .cgPoint, &origin), AXValueGetValue(s, .cgSize, &size) else { return nil }
            return CGRect(origin: origin, size: size)
        }
        nonmutating set {
            guard var origin = newValue?.origin, var size = newValue?.size else { return }
            if let p = AXValueCreate(.cgPoint, &origin) { set(kAXPositionAttribute, p) }
            if let s = AXValueCreate(.cgSize, &size) { set(kAXSizeAttribute, s) }
        }
    }
}

struct WindowInfo: Identifiable {
    var id: CGWindowID
    var pid: pid_t
    var title: String
    var frame: CGRect
    var image: CGImage?
}

enum AppWindows {
    static func list(pid: pid_t, settings: AppSettings) async -> [WindowInfo] {
        guard Permission.screen,
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: !settings.previewMinimized) else { return [] }
        let windows = content.windows.filter {
            $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.width > 100 && $0.frame.height > 80
                && ($0.isOnScreen || $0.title?.isEmpty == false)
        }
        let compact = settings.forceCompact || windows.count > Int(settings.compactThreshold)
        var result: [WindowInfo] = []
        for window in windows {
            var info = WindowInfo(id: window.windowID, pid: pid, title: window.title ?? "", frame: window.frame)
            if !compact {
                let config = SCStreamConfiguration()
                let scale = settings.previewWidth * 2 / window.frame.width
                config.width = Int(settings.previewWidth * 2)
                config.height = max(1, Int(window.frame.height * scale))
                config.showsCursor = false
                info.image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config)
            }
            result.append(info)
        }
        switch settings.previewSort {
        case .recent: break
        case .title: result.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .position: result.sort { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
        }
        return result
    }

    static func element(for info: WindowInfo) -> AX? {
        let windows = AX.app(info.pid).windows
        let sameTitle = windows.filter { $0.title == info.title }
        return sameTitle.first { $0.frame == info.frame } ?? sameTitle.first ?? windows.first { $0.frame == info.frame }
    }

    static func focus(_ info: WindowInfo) {
        if let window = element(for: info) {
            window.set(kAXMinimizedAttribute, kCFBooleanFalse)
            window.raise()
        }
        NSRunningApplication(processIdentifier: info.pid)?.activate()
    }

    /// What clicking a running app's icon does.
    static func click(_ app: NSRunningApplication, action: ClickAction) {
        let windows = Permission.accessibility ? AX.app(app.processIdentifier).windows : []
        if app.isHidden { app.unhide() }
        let open = windows.filter { !$0.minimized }
        if action == .focusOrMinimize, app.isActive, !open.isEmpty {
            open.forEach { $0.set(kAXMinimizedAttribute, kCFBooleanTrue) }
            return
        }
        if open.isEmpty { windows.forEach { $0.set(kAXMinimizedAttribute, kCFBooleanFalse) } }
        // Opening again also gives apps with no windows the chance to make one.
        if let url = app.bundleURL { NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) } else { app.activate() }
    }
}
