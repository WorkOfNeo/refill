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
    private let watcher: FormWatcher
    private var keys: Any?
    private var isAside = false
    private var closing = 0

    init(app: AppModel, openSlots: @escaping (UUID?) -> Void, openAccess: @escaping () -> Void) {
        model = PanelModel(app: app)
        watcher = FormWatcher(reader: model.reader)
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
        let view = PanelView(model: model, stage: stage, openSlots: { [weak self] in self?.hide(); openSlots($0) },
                             openAccess: { [weak self] in self?.hide(); openAccess() })
        panel.contentView = NSHostingView(rootView: StageView(stage: stage, margin: Self.margin) { view })
        model.close = { [weak self] in self?.hide() }
        model.point = { [weak self] in self?.ring.show(around: $0) }
        model.stepAside = { [weak self] in await self?.stepAside($0) }
    }

    var isShown: Bool { panel.isVisible && stage.isOpen }

    func toggle() { isShown && model.phase != .asking ? hide() : open() }

    private func open() {
        watcher.stop()
        model.reset()
        let place = NSEvent.mouseLocation
        guard AXIsProcessTrusted() else { model.fail(.needsAccess); present(at: place); return }
        switch BrowserReader.browserInFront() {
        case .failure(let problem):
            model.fail(.problem(problem))
            present(at: place)
        case .success(let app):
            present(at: place)
            Task { await model.load(pid: app.processIdentifier) }
        }
    }

    /// Opens away from the cursor, towards the side of the screen with more room.
    func present(at point: CGPoint, takesKeys: Bool = true) {
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let space = screen.visibleFrame
        let gap: CGFloat = 10
        let opensLeft = point.x + gap + PanelView.width > space.maxX - 8
        let opensUp = point.y - space.minY < min(430, space.height / 2)
        let room = (opensUp ? space.maxY - point.y : point.y - space.minY) - gap - 8
        let size = CGSize(width: PanelView.width, height: min(room, 680))
        var x = opensLeft ? point.x - gap - size.width : point.x + gap
        x = min(max(x, space.minX + 8), space.maxX - size.width - 8)
        let y = opensUp ? point.y + gap : point.y - gap - size.height
        stage.corner = opensUp ? (opensLeft ? .bottomTrailing : .bottomLeading) : (opensLeft ? .topTrailing : .topLeading)
        stage.room = size.height
        panel.setFrame(CGRect(origin: CGPoint(x: x, y: y), size: size).insetBy(dx: -Self.margin, dy: -Self.margin), display: true)
        closing += 1
        if takesKeys { panel.makeKeyAndOrderFront(nil); listen() } else { panel.orderFrontRegardless() }
        stage.isOpen = true
    }

    func hide() {
        guard stage.isOpen else { return }
        stage.isOpen = false
        ring.show(around: nil)
        // Passwords never get this far, and the watcher ends with the form.
        if let page = model.page, model.phase == .ready, model.app.asksAfterSending { watch(page, profile: model.profile) }
        model.reset()
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
        closing += 1
        let this = closing
        Task {
            try? await Task.sleep(for: .seconds(0.16))
            if this == closing { panel.orderOut(nil) }
        }
    }

    private func watch(_ page: Page, profile: UUID) {
        watcher.start(page) { [weak self] sent in
            guard let self, !self.isShown else { return }
            self.model.reset()
            guard self.model.ask(sent, profile: profile) else { self.model.reset(); return }
            let space = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
            // In the corner and without the keyboard, so it never interrupts typing.
            self.present(at: CGPoint(x: space.maxX - 10, y: space.maxY - 4), takesKeys: false)
            let this = self.closing
            Task {
                try? await Task.sleep(for: .seconds(20))
                while self.model.isHovered, this == self.closing { try? await Task.sleep(for: .seconds(1)) }
                if this == self.closing { self.hide() }
            }
        }
    }

    private func stepAside(_ aside: Bool) async {
        isAside = aside
        if aside { panel.orderOut(nil) } else { panel.makeKeyAndOrderFront(nil) }
        try? await Task.sleep(for: .seconds(0.15))
    }

    func windowDidResignKey(_ notification: Notification) {
        // Opening a menu on the page can take the keyboard for a moment.
        if !isAside, !model.isWorking, model.phase != .asking { hide() }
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
        if command, let digit = event.charactersIgnoringModifiers.flatMap(Int.init), digit > 0 { model.select(number: digit - 1); return true }
        switch event.keyCode {
        case 53: if model.expanded != nil { model.expanded = nil } else { hide() }
        case 36, 76: model.primary()
        case 1 where command: model.save()
        case 6 where command && !isTyping: model.undo()
        case 123 where !isTyping: model.selectNext(-1)
        case 124 where !isTyping: model.selectNext(1)
        case 125 where !isTyping: model.moveCursor(1)
        case 126 where !isTyping: model.moveCursor(-1)
        case 49 where !isTyping: if let id = model.cursor { model.toggle(id) }
        default: return false
        }
        return true
    }
}

@MainActor @Observable
final class Stage {
    var isOpen = false
    var corner = Alignment.topLeading
    /// Height available to the popover.
    var room: CGFloat = 660

    var anchor: UnitPoint {
        switch corner {
        case .topTrailing: .topTrailing
        case .bottomLeading: .bottomLeading
        case .bottomTrailing: .bottomTrailing
        default: .topLeading
        }
    }
}

/// Grows out of the cursor and leaves the same way.
struct StageView<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var stage: Stage
    var margin: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        content
            .shadow(color: .black.opacity(0.22), radius: 16, y: 8)
            .scaleEffect(stage.isOpen || still ? 1 : 0.92, anchor: stage.anchor)
            .opacity(stage.isOpen ? 1 : 0)
            .animation(still ? .easeOut(duration: 0.15) : .spring(response: stage.isOpen ? 0.3 : 0.18, dampingFraction: 1), value: stage.isOpen)
            .padding(margin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: stage.corner)
    }
}

/// A ring on the page around the field the pointer is on in the popover. Clicks go through it.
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
        guard let frame, frame.width > 0, frame.height > 0 else { window.orderOut(nil); return }
        window.setFrame(frame.flipped.insetBy(dx: -5, dy: -5), display: true)
        window.orderFront(nil)
    }
}

extension CGRect {
    /// Between AppKit coordinates (origin bottom left) and Accessibility coordinates (origin top left).
    @MainActor var flipped: CGRect {
        CGRect(x: minX, y: (NSScreen.screens.first?.frame.height ?? 0) - maxY, width: width, height: height)
    }
}
