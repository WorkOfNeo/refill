import AppKit
import Observation
import RefillCore

/// What the popover shows and does.
@MainActor @Observable
final class PanelModel {
    enum Phase: Equatable {
        case reading, ready, needsAccess
        /// A form was just sent, and some answers on it are new.
        case asking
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
        var name: String { identity.kind?.name ?? identity.name }
        var isFill: Bool { if case .fill = offer { true } else { false } }
        var isSave: Bool { if case .save = offer { true } else { false } }
        var isMissing: Bool { if case .missing = offer { true } else { false } }
        var slot: Slot? {
            switch offer {
            case .fill(let slot, _), .known(let slot): slot
            case .save(let slot, _), .missing(let slot): slot
            case .refused: nil
            }
        }
    }

    private(set) var phase = Phase.reading
    private(set) var host = ""
    private(set) var skipped: [String] = []
    private(set) var profile: UUID
    private(set) var coverage: [UUID: Coverage] = [:]
    var rows: [Row] = []
    var cursor: Int?
    /// The row whose saved values are listed under it.
    var expanded: Int?
    private(set) var isWorking = false
    private(set) var canUndo = false

    @ObservationIgnored let app: AppModel
    @ObservationIgnored let reader = BrowserReader()
    @ObservationIgnored var close: () -> Void = {}
    /// Gives the browser the keyboard while a stubborn field is typed into.
    @ObservationIgnored var stepAside: (Bool) async -> Void = { _ in }
    @ObservationIgnored var point: (CGRect?) -> Void = { _ in }
    @ObservationIgnored private(set) var isHovered = false
    @ObservationIgnored private(set) var page: Page?
    @ObservationIgnored private var run = 0

    init(app: AppModel) {
        self.app = app
        profile = app.vault.profiles[0].id
    }

    var fills: [Row] { rows.filter(\.isFill) }
    var saves: [Row] { rows.filter(\.isSave) }
    var blanks: [Row] { rows.filter(\.isMissing) }
    var fillCount: Int { fills.count { $0.isOn && $0.state != .done } }
    var saveCount: Int { saves.count { $0.isOn && $0.state != .done } }
    var known: Int { rows.count { if case .known = $0.offer { true } else { false } } }
    var profileName: String { app.vault.profiles.first { $0.id == profile }?.name ?? "" }
    var refused: [String] {
        var seen: [String] = []
        for case .refused(let refusal) in rows.map(\.offer) where !seen.contains(refusal.name) { seen.append(refusal.name) }
        return seen
    }

    func reset() {
        run += 1
        phase = .reading
        host = ""
        page = nil
        rows = []
        skipped = []
        coverage = [:]
        cursor = nil
        expanded = nil
        canUndo = false
        isWorking = false
        isHovered = false
    }

    func load(pid: pid_t) async {
        let current = run
        let result = await reader.read(pid: pid)
        guard current == run else { return }
        switch result {
        case .success(let page): show(page)
        case .failure(let problem): phase = .problem(problem)
        }
    }

    func show(_ page: Page) {
        self.page = page
        host = page.host
        skipped = page.skipped
        measure()
        let profiles = app.vault.profiles
        // The one used here before, else the one that knows most of the form.
        let best = profiles.max { (coverage[$0.id]?.answered ?? 0) < (coverage[$1.id]?.answered ?? 0) }
        let top = profiles.first { coverage[$0.id]?.answered == best.flatMap { coverage[$0.id]?.answered } }
        profile = app.vault.lastProfile[page.host].flatMap { last in profiles.first { $0.id == last }?.id } ?? top?.id ?? profiles[0].id
        build()
        phase = app.problem.map(Phase.broken) ?? .ready
    }

    /// Offers the new answers of a form that was sent. False when there are none.
    func ask(_ page: Page, profile: UUID) -> Bool {
        self.page = page
        host = page.host
        self.profile = app.vault.profiles.contains { $0.id == profile } ? profile : app.vault.profiles[0].id
        build()
        rows = rows.filter { row in
            if case .save(_, nil) = row.offer { row.isOn } else { false }
        }
        phase = .asking
        return !rows.isEmpty && app.problem == nil
    }

    func fail(_ phase: Phase) { self.phase = phase }

    private func build() {
        guard let page else { return }
        rows = page.fields.map { field in
            let identity = Identifier.identify(field)
            let offer = Offer.make(for: field, identity: identity, host: page.host, vault: app.vault, profile: profile)
            let foreign = page.foreignHosts[field.id]
            var isOn = foreign == nil && !Self.isOneOff(field, identity)
            if case .save(_, let replaces) = offer { isOn = isOn && identity.isNamed && replaces == nil }
            return Row(field: field, identity: identity, offer: offer, foreignHost: foreign, isOn: isOn, newName: identity.isNamed ? identity.name : "")
        }
    }

    private func measure() {
        guard let page else { return }
        let questions = page.fields.map { (field: $0, identity: Identifier.identify($0)) }
        for profile in app.vault.profiles {
            coverage[profile.id] = Coverage.of(profile.id, questions, host: page.host, vault: app.vault)
        }
    }

    /// Travel dates and the like are rarely the same twice, so saving them is up to the person.
    private static func isOneOff(_ field: FormField, _ identity: Identity) -> Bool {
        identity.kind == nil && (field.control == .date || field.control == .dateParts) && !field.entered.isEmpty
    }

    // MARK: Profiles

    func select(_ id: UUID) {
        guard id != profile, !isWorking else { return }
        let isAsking = phase == .asking
        let asked = Set(rows.map(\.id))
        profile = id
        expanded = nil
        canUndo = false
        build()
        if isAsking { rows = rows.filter { asked.contains($0.id) && $0.isSave } }
    }

    func selectNext(_ step: Int) {
        let ids = app.vault.profiles.map(\.id)
        guard let at = ids.firstIndex(of: profile) else { return }
        select(ids[min(max(at + step, 0), ids.count - 1)])
    }

    func select(number: Int) {
        let profiles = app.vault.profiles
        if profiles.indices.contains(number) { select(profiles[number].id) }
    }

    // MARK: Choices

    func toggle(_ id: Int) { edit(id) { if $0.state != .done { $0.isOn.toggle() } } }

    func expand(_ id: Int) {
        guard let slot = rows.first(where: { $0.id == id })?.slot, !slot.ranked(for: host).isEmpty else { return }
        expanded = expanded == id ? nil : id
    }

    /// Uses a value for this form. Where the profile had nothing, it keeps the value.
    func pick(_ value: SavedValue, of slot: Slot, for id: Int) {
        if rows.first(where: { $0.id == id })?.isMissing == true {
            app.change { $0.choose(value.id, for: slot.id, in: profile) }
            measure()
        }
        edit(id) { $0.offer = .fill(slot: slot, value: value); $0.isOn = true; $0.state = .idle }
        expanded = nil
    }

    /// Whether the row's value differs from the profile's own.
    func isOnce(_ row: Row) -> Bool {
        guard case .fill(let slot, let value) = row.offer else { return false }
        return app.vault.value(of: slot, in: profile)?.id != value.id
    }

    func keepInProfile(_ row: Row) {
        guard case .fill(let slot, let value) = row.offer else { return }
        app.change { $0.choose(value.id, for: slot.id, in: profile) }
    }

    func send(_ id: Int, to slot: UUID?) { edit(id) { $0.target = slot; $0.isOn = true } }

    func rename(_ id: Int, _ name: String) {
        edit(id) { $0.newName = name; $0.isOn = !name.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// Uses a slot for a field Refill did not recognise, and remembers it for this site.
    func connect(_ id: Int, to slot: Slot) {
        guard let row = rows.first(where: { $0.id == id }),
              let value = app.vault.value(of: slot, in: profile) ?? slot.ranked(for: host).first else { return }
        app.change { $0.link(row.identity, host: host, to: slot.id) }
        pick(value, of: slot, for: id)
        measure()
    }

    func moveCursor(_ step: Int) {
        let ids = (fills + saves + blanks).map(\.id)
        guard !ids.isEmpty else { return }
        let at = cursor.flatMap { ids.firstIndex(of: $0) }
        focus(ids[at.map { min(max($0 + step, 0), ids.count - 1) } ?? (step > 0 ? 0 : ids.count - 1)])
    }

    /// Rings the field on the page, so it is clear where the value goes.
    func focus(_ id: Int?) {
        cursor = id
        guard let id, phase == .ready else { point(nil); return }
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

    func primary() {
        if phase == .asking { save() } else if fillCount > 0 { fill() } else if saveCount > 0 { save() } else { close() }
    }

    func fill() {
        let jobs = fills.filter { $0.isOn && $0.state != .done }
        guard !jobs.isEmpty, !isWorking else { return }
        isWorking = true
        expanded = nil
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
                vault.lastProfile[self.host] = self.profile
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
                vault.save(job.text, for: identity, host: self.host, profile: self.profile, into: job.target)
            }
            vault.lastProfile[self.host] = self.profile
        }
        if let problem = app.problem { phase = .broken(problem); return }
        for job in jobs { finish(job) }
        measure()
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
