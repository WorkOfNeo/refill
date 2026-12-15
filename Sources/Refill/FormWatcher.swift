import AppKit
import RefillCore

/// Follows the one form Refill was opened on until it is sent or left, then hands over what was typed.
/// It looks at that form only, never at keystrokes, and forgets everything when it stops.
@MainActor
final class FormWatcher {
    private let reader: BrowserReader
    private var task: Task<Void, Never>?
    private var clicks: Any?
    private var isLooking = false
    private var last: [FormField] = []
    private var isSent = false

    init(reader: BrowserReader) { self.reader = reader }

    /// Calls `sent` with the form as it was just before it went away.
    func start(_ page: Page, sent: @escaping (Page) -> Void) {
        stop()
        let start = page.fields
        last = start
        let ignored = Set(start.filter { Identifier.identify($0).refusal != nil }.map(\.id))
        // A click may be the one on Send, so look before the page reacts. Only mouse clicks are noticed, not keys.
        clicks = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated { _ = self.map { watcher in Task { await watcher.look(ignored) } } }
        }
        task = Task { [weak self] in
            let end = Date(timeIntervalSinceNow: 45 * 60)
            while !Task.isCancelled, Date() < end, NSRunningApplication(processIdentifier: page.pid)?.isTerminated == false {
                try? await Task.sleep(for: .seconds(0.5))
                guard let self, !Task.isCancelled else { return }
                await self.look(ignored)
                if self.isSent {
                    var result = page
                    // A menu that still shows what it showed at the start was not an answer.
                    result.fields = self.last.filter { field in
                        !(field.control == .choice && start.first { $0.id == field.id }?.value == field.value)
                    }
                    self.stop()
                    sent(result)
                    return
                }
            }
            self?.stop()
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        if let clicks { NSEvent.removeMonitor(clicks) }
        clicks = nil
        last = []
        isSent = false
    }

    private func look(_ ignored: Set<Int>) async {
        guard !isLooking, !isSent, task != nil else { return }
        isLooking = true
        defer { isLooking = false }
        let now = await reader.glance(ignoring: ignored)
        guard task != nil else { return }
        let before = last.count { !$0.entered.isEmpty }
        let after = now.fields.count { !$0.entered.isEmpty }
        if !now.isThere || (now.isInFront && before >= 2 && after == 0) {
            isSent = true   // the form is gone, or the page emptied it after sending
        } else if now.isInFront {
            last = now.fields
        }
    }
}
