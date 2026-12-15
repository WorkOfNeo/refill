import Foundation

public struct SavedValue: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var text: String
    /// Sites where this value was used, so each site gets the right one of several.
    public var hosts: [String] = []
    public var lastUsed = Date()

    public init(text: String, hosts: [String] = [], lastUsed: Date = Date()) {
        self.text = text
        self.hosts = hosts
        self.lastUsed = lastUsed
    }
}

public struct Slot: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var kind: Kind?
    public var name: String
    public var values: [SavedValue]

    public init(kind: Kind? = nil, name: String, values: [SavedValue] = []) {
        self.kind = kind
        self.name = name
        self.values = values
    }

    public var symbol: String { kind?.symbol ?? "text.cursor" }

    /// Also true for the same answer in another language: "Mand" when "Male" is saved.
    public func holds(_ text: String) -> Bool {
        values.contains { $0.text == text || Answers.match(Answers.names(for: $0.text, kind: kind), in: [text]) != nil }
    }

    /// The value used on this site first, then the most recent.
    public func ranked(for host: String) -> [SavedValue] {
        values.filter { !$0.text.isEmpty }.sorted {
            let a = $0.hosts.contains(host), b = $1.hosts.contains(host)
            return a == b ? $0.lastUsed > $1.lastUsed : a
        }
    }
}

public struct Vault: Codable, Equatable, Sendable {
    public var version = 1
    public var slots: [Slot] = []
    /// Fields the person pointed at a slot: "host|field key" to slot.
    public var links: [String: UUID] = [:]

    public init(slots: [Slot] = []) { self.slots = slots }

    public func slot(for identity: Identity, host: String) -> Slot? {
        if let linked = links[link(identity, host)], let slot = slots.first(where: { $0.id == linked }) { return slot }
        if let kind = identity.kind { return slots.first { $0.kind == kind } }
        guard identity.isNamed else { return nil }
        let name = Words.normalized(identity.name)
        return slots.first { Words.normalized($0.name) == name }
    }

    /// Saves what was typed. Returns the slot it went to.
    @discardableResult
    public mutating func save(_ text: String, for identity: Identity, host: String, into target: UUID? = nil, now: Date = Date()) -> UUID? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, identity.refusal == nil, Identifier.refusal(value: text) == nil else { return nil }
        let found = target.flatMap { id in slots.first { $0.id == id } } ?? slot(for: identity, host: host)
        let id: UUID
        if let found {
            id = found.id
        } else {
            let slot = Slot(kind: identity.kind, name: identity.kind?.name ?? identity.name)
            slots.append(slot)
            id = slot.id
        }
        // An unnamed field can only be found again by its place on this site.
        if target != nil || !identity.isNamed { links[link(identity, host)] = id }
        let at = slots.firstIndex { $0.id == id }!
        if let same = slots[at].values.firstIndex(where: { $0.text == text }) {
            touch(at, same, host, now)
        } else {
            slots[at].values.append(SavedValue(text: text, hosts: host.isEmpty ? [] : [host], lastUsed: now))
            claim(at, slots[at].values.count - 1, host)
        }
        return id
    }

    public mutating func use(_ value: UUID, host: String, now: Date = Date()) {
        for s in slots.indices {
            if let v = slots[s].values.firstIndex(where: { $0.id == value }) { touch(s, v, host, now) }
        }
    }

    public mutating func link(_ identity: Identity, host: String, to slot: UUID) { links[link(identity, host)] = slot }

    /// Drops empty slots and links that point at nothing.
    public mutating func tidy() {
        for s in slots.indices { slots[s].values.removeAll { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
        slots.removeAll { $0.values.isEmpty }
        let ids = Set(slots.map(\.id))
        links = links.filter { ids.contains($0.value) }
    }

    private mutating func touch(_ s: Int, _ v: Int, _ host: String, _ now: Date) {
        slots[s].values[v].lastUsed = now
        claim(s, v, host)
    }

    /// Within a slot, a site remembers one value: the last one used there.
    private mutating func claim(_ s: Int, _ v: Int, _ host: String) {
        guard !host.isEmpty else { return }
        for i in slots[s].values.indices { slots[s].values[i].hosts.removeAll { $0 == host } }
        slots[s].values[v].hosts.append(host)
    }

    private func link(_ identity: Identity, _ host: String) -> String { host + "|" + identity.key }
}

/// What to offer for one field.
public enum Offer: Equatable, Sendable {
    case fill(slot: Slot, value: SavedValue)
    case save(existing: Slot?)
    case known(slot: Slot)
    case nothing
    case refused(Refusal)

    public static func make(for field: FormField, identity: Identity, host: String, vault: Vault) -> Offer {
        if let refusal = identity.refusal { return .refused(refusal) }
        let slot = vault.slot(for: identity, host: host)
        let entered = field.answer(identity.kind)
        if entered.isEmpty {
            guard let slot, let value = slot.ranked(for: host).first else { return .nothing }
            return .fill(slot: slot, value: value)
        }
        if let slot, slot.holds(entered) { return .known(slot: slot) }
        return .save(existing: slot)
    }
}
