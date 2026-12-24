import AppKit
import AppIntents
import Combine

@main
enum Main {
    @MainActor static func main() {
        let delegate = AppDelegate()
        NSApplication.shared.delegate = delegate
        withExtendedLifetime(delegate) { NSApplication.shared.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var controller: DockController?
    private var watcher: AnyCancellable?

    func applicationDidFinishLaunching(_: Notification) {
        let file = StateFile(url: Places.support.appending(path: "state.json"))
        do {
            let state = try file.load()
            let controller = DockController(state: state, file: file)
            self.controller = controller
            DockController.shared = controller
        } catch {
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
            return
        }
        guard let controller else { return }
        makeMainMenu()
        watcher = controller.$state.map(\.settings.mode).removeDuplicates().sink { [weak self] in self?.apply($0) }
        controller.start()
        LiveState.shared.start()
        Task {
            if let filter = try? await DockFocusFilter.current { _ = try? await filter.perform() }
        }
        if controller.state.docks.isEmpty { Screens.welcome() }
        else if controller.state.settings.showManagerOnLaunch { Screens.manager() }
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        Screens.manager()
        return false
    }

    func applicationWillTerminate(_: Notification) {
        guard let controller else { return }
        Shelf.clearTemporary()
        controller.save()
        NativeDock.apply(hidden: false)
    }

    private func apply(_ mode: AppMode) {
        NSApp.setActivationPolicy(mode == .menuBar ? .accessory : .regular)
        if mode == .dockIcon {
            statusItem.map(NSStatusBar.system.removeStatusItem)
            statusItem = nil
        } else if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "Berth")
            item.menu = NSMenu()
            item.menu?.delegate = self
            statusItem = item
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for dock in controller?.state.docks ?? [] {
            let item = menu.addItem(withTitle: dock.name, action: #selector(toggleDock), keyEquivalent: "")
            item.target = self
            item.representedObject = dock.id
            item.state = dock.visible ? .on : .off
            item.toolTip = dock.hotkey?.label
        }
        if let state = controller?.state, !state.profiles.isEmpty {
            menu.addItem(.separator())
            for profile in state.profiles {
                let item = menu.addItem(withTitle: profile.name, action: #selector(applyProfile), keyEquivalent: "")
                item.target = self
                item.representedObject = profile.id
                item.state = state.isActive(profile) ? .on : .off
                item.toolTip = profile.hotkey?.label
            }
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "New Dock", action: #selector(newDock), keyEquivalent: "n").target = self
        menu.addItem(withTitle: "Manage Docks…", action: #selector(manage), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkUpdates), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Berth", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func toggleDock(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { controller?.update(id) { $0.visible.toggle() } }
    }
    @objc private func applyProfile(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { controller?.applyProfile(id) }
    }
    @objc private func newDock() { if let id = controller?.addDock() { Screens.manager(select: id) } }
    @objc private func manage() { Screens.manager() }
    @objc private func checkUpdates() { Task { await Updater.shared.checkAndTell() } }

    /// Without this, copy and paste do not work in Berth's text fields.
    private func makeMainMenu() {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let menu = NSMenu(title: title)
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            return menu
        }
        let app = submenu("Berth")
        app.addItem(withTitle: "About Berth", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(withTitle: "Check for Updates…", action: #selector(checkUpdates), keyEquivalent: "").target = self
        app.addItem(withTitle: "Manage Docks…", action: #selector(manage), keyEquivalent: ",").target = self
        app.addItem(withTitle: "Quit Berth", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = submenu("Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = submenu("Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        NSApp.mainMenu = main
    }
}
