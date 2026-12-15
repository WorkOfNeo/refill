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

    /// The saved value that gives this answer, also when the page says it in another language: "Mand" for "Male".
    public func value(saying text: String) -> SavedValue? {
        values.first { $0.text == text } ?? values.first { Answers.match(Answers.names(for: $0.text, kind: kind), in: [text]) != nil }
    }

    /// The value used on this site first, then the most recent.
    public func ranked(for host: String) -> [SavedValue] {
        values.filter { !$0.text.isEmpty }.sorted {
            let a = $0.hosts.contains(host), b = $1.hosts.contains(host)
            return a == b ? $0.lastUsed > $1.lastUsed : a
        }
    }
}

/// A choice of one saved value per slot. Profiles share the values, so "Business with personal address" holds
/// no copy of the address, and a correction reaches every profile that uses it.
public struct Profile: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    /// Slot to value.
    public var choices: [UUID: UUID] = [:]

    public init(name: String, choices: [UUID: UUID] = [:]) {
        self.name = name
        self.choices = choices
    }
}

public struct Vault: Codable, Equatable, Sendable {
    public var version = 2
    public var slots: [Slot] = []
    /// Never empty.
    public var profiles: [Profile]
    /// The profile last used on each site.
    public var lastProfile: [String: UUID] = [:]
    /// Fields the person pointed at a slot: "host|field key" to slot.
    public var links: [String: UUID] = [:]

    public init() { profiles = [Profile(name: "Personal")] }

    private enum CodingKeys: CodingKey { case version, slots, profiles, lastProfile, links }

    /// Version 1 had no profiles: everything saved then goes into a first one.
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        slots = try box.decode([Slot].self, forKey: .slots)
        links = try box.decodeIfPresent([String: UUID].self, forKey: .links) ?? [:]
        lastProfile = try box.decodeIfPresent([String: UUID].self, forKey: .lastProfile) ?? [:]
        profiles = try box.decodeIfPresent([Profile].self, forKey: .profiles) ?? []
        if profiles.isEmpty {
            let first = slots.compactMap { slot in slot.ranked(for: "").first.map { (slot.id, $0.id) } }
            profiles = [Profile(name: "Personal", choices: Dictionary(uniqueKeysWithValues: first))]
        }
    }

    public func value(of slot: Slot, in profile: UUID) -> SavedValue? {
        guard let chosen = profiles.first(where: { $0.id == profile })?.choices[slot.id] else { return nil }
        return slot.values.first { $0.id == chosen && !$0.text.isEmpty }
    }

    public mutating func choose(_ value: UUID?, for slot: UUID, in profile: UUID) {
        guard let at = profiles.firstIndex(where: { $0.id == profile }) else { return }
        profiles[at].choices[slot] = value
    }

    /// Names of the profiles that use a value, for telling values apart.
    public func users(of value: UUID, in slot: UUID) -> [String] {
        profiles.filter { $0.choices[slot] == value }.map(\.name)
    }

    public func slot(for identity: Identity, host: String) -> Slot? {
        if let linked = links[link(identity, host)], let slot = slots.first(where: { $0.id == linked }) { return slot }
        if let kind = identity.kind { return slots.first { $0.kind == kind } }
        guard identity.isNamed else { return nil }
        let name = Words.normalized(identity.name)
        return slots.first { Words.normalized($0.name) == name }
    }

    /// Saves what was typed and makes it the profile's answer. Returns the slot it went to.
    @discardableResult
    public mutating func save(_ text: String, for identity: Identity, host: String, profile: UUID, into target: UUID? = nil, now: Date = Date()) -> UUID? {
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
        let value: UUID
        if let same = slots[at].value(saying: text) {
            value = same.id
        } else {
            let new = SavedValue(text: text)
            slots[at].values.append(new)
            value = new.id
        }
        choose(value, for: id, in: profile)
        use(value, host: host, now: now)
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
        let values = Set(slots.flatMap(\.values).map(\.id))
        for p in profiles.indices { profiles[p].choices = profiles[p].choices.filter { ids.contains($0.key) && values.contains($0.value) } }
        if profiles.isEmpty { profiles = [Profile(name: "Personal")] }
        let known = Set(profiles.map(\.id))
        lastProfile = lastProfile.filter { known.contains($0.value) }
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

/// What to offer for one field, given the chosen profile.
public enum Offer: Equatable, Sendable {
    case fill(slot: Slot, value: SavedValue)
    /// Typed on the page. `replaces` is what the profile has now, if it has something else.
    case save(existing: Slot?, replaces: SavedValue?)
    case known(slot: Slot)
    /// The profile has nothing here, though the slot may hold values from other profiles.
    case missing(slot: Slot?)
    case refused(Refusal)

    public static func make(for field: FormField, identity: Identity, host: String, vault: Vault, profile: UUID) -> Offer {
        if let refusal = identity.refusal { return .refused(refusal) }
        let slot = vault.slot(for: identity, host: host)
        let value = slot.flatMap { vault.value(of: $0, in: profile) }
        let entered = field.answer(identity.kind)
        if entered.isEmpty {
            guard let slot, let value else { return .missing(slot: slot) }
            return .fill(slot: slot, value: value)
        }
        if let slot, let value, slot.value(saying: entered)?.id == value.id { return .known(slot: slot) }
        return .save(existing: slot, replaces: value)
    }
}

/// How much of a form a profile can answer. Fields Refill refuses don't count.
public struct Coverage: Equatable, Sendable {
    public var answered: Int
    public var total: Int
    public var percent: Int { total == 0 ? 0 : answered * 100 / total }
    public var isFull: Bool { total > 0 && answered == total }

    public init(answered: Int, total: Int) {
        self.answered = answered
        self.total = total
    }

    public static func of(_ profile: UUID, _ questions: [(field: FormField, identity: Identity)], host: String, vault: Vault) -> Coverage {
        let open = questions.filter { $0.identity.refusal == nil }
        let answered = open.count { question in
            guard let slot = vault.slot(for: question.identity, host: host), let value = vault.value(of: slot, in: profile) else { return false }
            return !question.field.steps(for: value.text, kind: question.identity.kind).isEmpty
        }
        return Coverage(answered: answered, total: open.count)
    }
}
