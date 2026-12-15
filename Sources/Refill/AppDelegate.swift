import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let app = AppModel()
    private var panel: PanelController!
    private var status: NSStatusItem!
    private var windows: [String: NSWindow] = [:]
    private let shelf = Shelf()

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = PanelController(app: app, openSlots: { [weak self] in self?.openSlots(on: $0) }, openAccess: { [weak self] in self?.openWelcome() })
        app.onShortcut = { [weak self] in self?.panel.toggle() }
        app.registerShortcut()

        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(systemSymbolName: "rectangle.and.pencil.and.ellipsis", accessibilityDescription: "Refill")
        status.button?.image = icon
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        NSApp.mainMenu = Self.mainMenu()

        if !AXIsProcessTrusted() || !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            openWelcome()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { AXIsProcessTrusted() ? openSlots() : openWelcome() }
        return false
    }

    /// Slots left without a value by the editor are dropped when its window closes.
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let key = windows.first(where: { $0.value === window })?.key else { return }
        windows[key] = nil
        if key == "slots" { app.change { $0.tidy() } }
        if windows.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add(menu, "Show form fields   \(app.shortcut.text)", #selector(showPanel))
        menu.addItem(.separator())
        add(menu, "Profiles and slots…", #selector(openSlots as () -> Void))
        add(menu, "Settings…", #selector(openSettings), ",")
        add(menu, "How it works…", #selector(openWelcome))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Refill", action: #selector(NSApplication.terminate), keyEquivalent: "q"))
    }

    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "") {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    @objc private func showPanel() { panel.toggle() }

    @objc private func openSlots() { openSlots(on: nil) }

    private func openSlots(on profile: UUID?) {
        if let profile { shelf.selection = .profile(profile) } else if shelf.selection == nil { shelf.selection = app.vault.profiles.first.map { .profile($0.id) } }
        open("slots", "Profiles and slots", resizable: true) { SlotsView(app: app, shelf: shelf) }
    }

    @objc private func openSettings() {
        open("settings", "Refill settings") { SettingsView(app: app, openWelcome: { [weak self] in self?.openWelcome() }) }
    }

    @objc private func openWelcome() {
        open("welcome", "Refill") {
            WelcomeView(app: app) {
                if let demo = Bundle.main.url(forResource: "demo", withExtension: "html"),
                   let browser = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) {
                    NSWorkspace.shared.open([demo], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration())
                }
            }
        }
    }

    private func open(_ key: String, _ title: String, resizable: Bool = false, @ViewBuilder _ view: () -> some View) {
        NSApp.setActivationPolicy(.regular)
        if windows[key] == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: view()))
            window.title = title
            window.styleMask = resizable ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.titled, .closable]
            if resizable { window.setContentSize(NSSize(width: 780, height: 540)) }
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            windows[key] = window
        }
        NSApp.activate()
        windows[key]?.makeKeyAndOrderFront(nil)
    }

    /// Text fields need an Edit menu for copy, paste and undo to work.
    private static func mainMenu() -> NSMenu {
        let main = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Hide Refill", action: #selector(NSApplication.hide), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Refill", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
        for menu in [appMenu, edit, window] {
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        return main
    }
}
