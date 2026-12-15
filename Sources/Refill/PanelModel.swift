import AppKit
import Observation
import RefillCore

/// What the shortcut panel shows and does.
@MainActor @Observable
final class PanelModel {
    enum Phase: Equatable {
        case reading, ready, needsAccess
        case problem(ReadProblem)
        case broken(String)
    }

    struct Row: Identifiable, Equatable {
        enum State: Equatable { case idle, done, failed }
        var field: FormField
        var identity: Identity
        var offer: Offer
        var foreignHost: String?
        var isOn: Bool
        var state = State.idle
        /// Where a new value goes when the person picked another slot than the suggested one.
        var target: UUID?
        var newName: String

        var id: Int { field.id }
        var text: String {
            if case .fill(_, let value) = offer { return value.text }
            return field.answer(identity.kind)
        }
        /// `text` the way a person writes it.
        var shown: String { Dates.spoken(text) ?? text }
        var isFill: Bool { if case .fill = offer { true } else { false } }
        var isSave: Bool { if case .save = offer { true } else { false } }
    }

    private(set) var phase = Phase.reading
    private(set) var host = ""
    private(set) var skipped: [String] = []
    var rows: [Row] = []
    var cursor: Int?
    private(set) var isWorking = false
    private(set) var canUndo = false

    @ObservationIgnored let app: AppModel
    @ObservationIgnored let reader = BrowserReader()
    @ObservationIgnored var close: () -> Void = {}
    /// Gives the browser the keyboard while a stubborn field is typed into.
    @ObservationIgnored var stepAside: (Bool) async -> Void = { _ in }
    @ObservationIgnored var point: (CGRect?) -> Void = { _ in }
    @ObservationIgnored private(set) var isHovered = false
    @ObservationIgnored private var run = 0

    init(app: AppModel) { self.app = app }

    var fills: [Row] { rows.filter(\.isFill) }
    var saves: [Row] { rows.filter(\.isSave) }
    var fillCount: Int { fills.count { $0.isOn && $0.state != .done } }
    var saveCount: Int { saves.count { $0.isOn && $0.state != .done } }
    var known: Int { rows.count { if case .known = $0.offer { true } else { false } } }
    var missing: [String] { rows.filter { $0.offer == .nothing }.map { $0.identity.kind?.name ?? $0.identity.name } }
    var refused: [String] {
        var seen: [String] = []
        for case .refused(let refusal) in rows.map(\.offer) where !seen.contains(refusal.name) { seen.append(refusal.name) }
        return seen
    }

    func reset() {
        run += 1
        phase = .reading
        host = ""
        rows = []
        skipped = []
        cursor = nil
        canUndo = false
        isWorking = false
        isHovered = false
    }

    func load(pid: pid_t) async -> Page? {
        let current = run
        let result = await reader.read(pid: pid)
        guard current == run else { return nil }
        switch result {
        case .success(let page):
            show(page)
            return page
        case .failure(let problem):
            phase = .problem(problem)
            return nil
        }
    }

    func show(_ page: Page) {
        host = page.host
        skipped = page.skipped
        rows = page.fields.map { field in
            let identity = Identifier.identify(field)
            let offer = Offer.make(for: field, identity: identity, host: page.host, vault: app.vault)
            let foreign = page.foreignHosts[field.id]
            return Row(field: field, identity: identity, offer: offer, foreignHost: foreign,
                       isOn: foreign == nil && (identity.isNamed || field.entered.isEmpty) && !Self.isOneOff(field, identity), newName: identity.isNamed ? identity.name : "")
        }
        phase = app.problem.map(Phase.broken) ?? .ready
    }

    /// Travel dates and the like are rarely the same twice, so saving them is up to the person.
    private static func isOneOff(_ field: FormField, _ identity: Identity) -> Bool {
        identity.kind == nil && (field.control == .date || field.control == .dateParts) && !field.entered.isEmpty
    }

    func fail(_ phase: Phase) { self.phase = phase }

    // MARK: Choices

    func toggle(_ id: Int) { edit(id) { if $0.state != .done { $0.isOn.toggle() } } }

    func pick(_ value: SavedValue, of slot: Slot, for id: Int) {
        edit(id) { $0.offer = .fill(slot: slot, value: value); $0.isOn = true; $0.state = .idle }
    }

    func send(_ id: Int, to slot: UUID?) { edit(id) { $0.target = slot; $0.isOn = true } }

    func rename(_ id: Int, _ name: String) {
        edit(id) { $0.newName = name; $0.isOn = !name.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// Uses a saved slot for a field Refill did not recognise, and remembers it for this site.
    func connect(_ id: Int, to slot: Slot) {
        guard let row = rows.first(where: { $0.id == id }), let value = slot.ranked(for: host).first else { return }
        app.change { $0.link(row.identity, host: host, to: slot.id) }
        pick(value, of: slot, for: id)
    }

    func moveCursor(_ step: Int) {
        let ids = (fills + saves).map(\.id)
        guard !ids.isEmpty else { return }
        let at = cursor.flatMap { ids.firstIndex(of: $0) }
        focus(ids[at.map { min(max($0 + step, 0), ids.count - 1) } ?? (step > 0 ? 0 : ids.count - 1)])
    }

    /// Rings the field on the page, so it is clear where the value goes.
    func focus(_ id: Int?) {
        cursor = id
        guard let id else { point(nil); return }
        Task {
            let frame = await reader.frame(of: id)
            if cursor == id { point(frame) }
        }
    }

    func hover(_ inside: Bool) {
        isHovered = inside
        if !inside { focus(nil) }
    }

    // MARK: Doing it

    func primary() { if fillCount > 0 { fill() } else if saveCount > 0 { save() } else { close() } }

    func fill() {
        let jobs = fills.filter { $0.isOn && $0.state != .done }
        guard !jobs.isEmpty, !isWorking else { return }
        isWorking = true
        point(nil)
        let current = run
        Task {
            var stubborn: [(row: Row, steps: [Step])] = []
            for job in jobs {
                let steps = job.field.steps(for: job.text, kind: job.identity.kind)
                if steps.isEmpty { edit(job.id) { $0.state = .failed }; continue }
                var left: [Step] = []
                for step in steps where await !reader.perform(step) { left.append(step) }
                guard current == run else { return }
                if left.isEmpty { finish(job) } else { stubborn.append((job, left)) }
            }
            if !stubborn.isEmpty {
                await stepAside(true)
                for (job, steps) in stubborn {
                    var isDone = true
                    for step in steps where await !reader.type(step) { isDone = false }
                    guard current == run else { return }
                    if isDone { finish(job) } else { edit(job.id) { $0.state = .failed } }
                }
                await stepAside(false)
            }
            isWorking = false
            canUndo = fills.contains { $0.state == .done }
            app.change { vault in
                for case (.fill(_, let value), .done) in self.fills.map({ ($0.offer, $0.state) }) { vault.use(value.id, host: self.host) }
            }
            if saveCount == 0, !rows.contains(where: { $0.state == .failed }) { await leave(current) }
        }
    }

    func undo() {
        guard canUndo, !isWorking else { return }
        canUndo = false
        let jobs = fills.filter { $0.state == .done }
        Task {
            for job in jobs {
                for step in job.field.undoSteps { _ = await reader.perform(step) }
                edit(job.id) { $0.state = .idle }
            }
        }
    }

    func save() {
        let jobs = saves.filter { $0.isOn && $0.state != .done }
        guard !jobs.isEmpty, !isWorking else { return }
        app.change { vault in
            for job in jobs {
                var identity = job.identity
                let name = job.newName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { identity.name = name }
                vault.save(job.text, for: identity, host: self.host, into: job.target)
            }
        }
        if let problem = app.problem { phase = .broken(problem); return }
        for job in jobs { finish(job) }
        let current = run
        if fillCount == 0 { Task { await leave(current) } }
    }

    private func finish(_ row: Row) { edit(row.id) { $0.state = .done } }

    /// Stays long enough to show the result, and for as long as the pointer rests on it.
    private func leave(_ current: Int) async {
        try? await Task.sleep(for: .seconds(1.3))
        while isHovered, current == run { try? await Task.sleep(for: .seconds(0.3)) }
        if current == run { close() }
    }

    private func edit(_ id: Int, _ change: (inout Row) -> Void) {
        if let at = rows.firstIndex(where: { $0.id == id }) { change(&rows[at]) }
    }
}
