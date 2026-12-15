import AppKit
import RefillCore
import SwiftUI

/// Can take the keyboard without pulling the browser out of focus.
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    private static let margin: CGFloat = 30   // room for the shadow
    let model: PanelModel
    private let panel: NSPanel
    private let ring = FieldRing()
    private let stage = Stage()
    private var keys: Any?
    private var isAside = false

    init(app: AppModel, openSlots: @escaping () -> Void, openAccess: @escaping () -> Void) {
        model = PanelModel(app: app)
        panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self
        panel.setAccessibilityLabel("Refill")
        let view = PanelView(model: model, openSlots: { [weak self] in self?.hide(); openSlots() },
                             openAccess: { [weak self] in self?.hide(); openAccess() })
        panel.contentView = NSHostingView(rootView: StageView(stage: stage, margin: Self.margin) { view })
        model.close = { [weak self] in self?.hide() }
        model.point = { [weak self] in self?.ring.show(around: $0) }
        model.stepAside = { [weak self] in await self?.stepAside($0) }
    }

    var isShown: Bool { panel.isVisible && stage.isOpen }

    func toggle() { isShown ? hide() : open() }

    private func open() {
        model.reset()
        guard AXIsProcessTrusted() else { model.fail(.needsAccess); present(over: nil); return }
        switch BrowserReader.browserInFront() {
        case .failure(let problem):
            model.fail(.problem(problem))
            present(over: nil)
        case .success(let app):
            present(over: Self.window(of: app.processIdentifier))
            Task { _ = await model.load(pid: app.processIdentifier) }
        }
    }

    func present(over window: CGRect?) {
        let screen = window.flatMap { frame in NSScreen.screens.max { $0.frame.intersection(frame).area < $1.frame.intersection(frame).area } }
            ?? NSScreen.main ?? NSScreen.screens[0]
        let space = screen.visibleFrame
        let size = CGSize(width: PanelView.width + Self.margin * 2, height: min(660, space.height))
        let target = window?.intersection(space) ?? space
        let right = min(target.maxX - 20, space.maxX - 12) + Self.margin
        let top = min(target.maxY - 92, space.maxY - 12) + Self.margin
        panel.setFrame(CGRect(x: max(right - size.width, space.minX), y: max(top - size.height, space.minY), width: size.width, height: size.height), display: true)
        panel.makeKeyAndOrderFront(nil)
        stage.isOpen = true
        listen()
    }

    func hide() {
        guard stage.isOpen else { return }
        stage.isOpen = false
        ring.show(around: nil)
        model.reset()
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
        Task {
            try? await Task.sleep(for: .seconds(0.16))
            if !stage.isOpen { panel.orderOut(nil) }
        }
    }

    private func stepAside(_ aside: Bool) async {
        isAside = aside
        if aside { panel.orderOut(nil) } else { panel.makeKeyAndOrderFront(nil) }
        try? await Task.sleep(for: .seconds(0.15))
    }

    func windowDidResignKey(_ notification: Notification) {
        // Opening a menu on the page can take the keyboard for a moment.
        if !isAside, !model.isWorking { hide() }
    }

    private func listen() {
        guard keys == nil else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return MainActor.assumeIsolated { self.handle(event) } ? nil : event
        }
    }

    private func handle(_ event: NSEvent) -> Bool {
        let command = event.modifierFlags.contains(.command)
        let isTyping = panel.firstResponder is NSText
        switch event.keyCode {
        case 53: hide()
        case 36, 76: model.primary()
        case 1 where command: model.save()
        case 6 where command && !isTyping: model.undo()
        case 125 where !isTyping: model.moveCursor(1)
        case 126 where !isTyping: model.moveCursor(-1)
        case 49 where !isTyping: if let id = model.cursor { model.toggle(id) }
        default: return false
        }
        return true
    }

    /// The front window of the browser in AppKit coordinates. Window bounds need no extra permission.
    private static func window(of pid: pid_t) -> CGRect? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in list where info[kCGWindowOwnerPID as String] as? pid_t == pid && info[kCGWindowLayer as String] as? Int == 0 {
            if let bounds = info[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds), frame.height > 200 {
                return frame.flipped
            }
        }
        return nil
    }
}

@MainActor @Observable
final class Stage { var isOpen = false }

/// Grows out of the corner it sits in and leaves the same way.
struct StageView<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var stage: Stage
    var margin: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        content
            .shadow(color: .black.opacity(0.22), radius: 16, y: 8)
            .scaleEffect(stage.isOpen || still ? 1 : 0.94, anchor: .topTrailing)
            .opacity(stage.isOpen ? 1 : 0)
            .animation(still ? .easeOut(duration: 0.15) : .spring(response: stage.isOpen ? 0.3 : 0.18, dampingFraction: 1), value: stage.isOpen)
            .padding(margin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}

/// A ring on the page around the field the pointer is on in the panel. Clicks go through it.
@MainActor
private final class FieldRing {
    private let window: NSWindow

    init() {
        window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        window.contentView = NSHostingView(rootView: RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.refill, lineWidth: 3))
    }

    func show(around frame: CGRect?) {
        guard let frame, frame.width > 0 else { window.orderOut(nil); return }
        window.setFrame(frame.flipped.insetBy(dx: -5, dy: -5), display: true)
        window.orderFront(nil)
    }
}

extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }

    /// Between AppKit coordinates (origin bottom left) and Accessibility coordinates (origin top left).
    @MainActor var flipped: CGRect {
        CGRect(x: minX, y: (NSScreen.screens.first?.frame.height ?? 0) - maxY, width: width, height: height)
    }
}
