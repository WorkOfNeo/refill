import CoreGraphics
import Foundation

/// One question on the page. Usually one input, but a row of radio buttons or a day, month and year are one question too.
public struct FormField: Identifiable, Equatable, Sendable {
    public enum Control: String, Sendable {
        case text, multiline, number
        /// A browser menu, a menu the page builds itself, and radio buttons.
        case choice, combo, options
        /// A date picker, and a date split over three inputs.
        case date, dateParts
    }

    public struct Option: Equatable, Sendable {
        public var id: Int
        public var title: String
        public init(id: Int, title: String) { self.id = id; self.title = title }
    }

    public struct Part: Equatable, Sendable {
        public var part: DatePart
        public var id: Int
        public var isMenu: Bool
        public var placeholder: String
        public var value: String
        public init(part: DatePart, id: Int, isMenu: Bool = false, placeholder: String = "", value: String = "") {
            self.part = part; self.id = id; self.isMenu = isMenu; self.placeholder = placeholder; self.value = value
        }
    }

    public var id: Int
    public var control: Control
    public var label: String
    public var placeholder: String
    public var domID: String
    /// The last short text before the field, for pages that don't tie labels to inputs.
    public var nearby: String
    public var value: String
    public var isSecure: Bool
    /// Screen position, origin at the top left of the main screen.
    public var frame: CGRect
    public var options: [Option] = []
    public var parts: [Part] = []

    public init(id: Int, control: Control = .text, label: String = "", placeholder: String = "", domID: String = "",
                nearby: String = "", value: String = "", isSecure: Bool = false, frame: CGRect = .zero) {
        self.id = id
        self.control = control
        self.label = label
        self.placeholder = placeholder
        self.domID = domID
        self.nearby = nearby
        self.value = value
        self.isSecure = isSecure
        self.frame = frame
    }

    /// What the person typed or picked. A menu still on "Choose…" counts as empty.
    public var entered: String {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        switch control {
        case .choice, .combo: return Answers.isPrompt(text) ? "" : text
        case .dateParts:
            func number(_ part: DatePart) -> Int? { parts.first { $0.part == part }.flatMap { Answers.number($0.value, part) } }
            guard let day = number(.day), let month = number(.month), let year = number(.year) else { return "" }
            return Dates.iso(year: year, month: month, day: day) ?? ""
        default: return text
        }
    }

    /// `entered` the way a slot keeps it: birthdays always as year-month-day, whatever the page's own format.
    public func answer(_ kind: Kind?) -> String {
        guard kind == .birthday, control != .date, control != .dateParts else { return entered }
        return Dates.parse(entered, pattern: placeholder) ?? entered
    }
}

/// What a field is asking for.
public struct Identity: Equatable, Sendable {
    public var kind: Kind?
    /// Shown to the person, and the name of a new slot.
    public var name: String
    public var isNamed: Bool
    /// Recognises the same field the next time the page opens.
    public var key: String
    public var refusal: Refusal?

    public init(kind: Kind?, name: String, isNamed: Bool = true, key: String, refusal: Refusal? = nil) {
        self.kind = kind
        self.name = name
        self.isNamed = isNamed
        self.key = key
        self.refusal = refusal
    }

    public var symbol: String { kind?.symbol ?? "text.cursor" }
}

public enum Words {
    /// "billingCity_2" and "Billing city 2" both become ["billing", "city", "2"].
    public static func split(_ text: String) -> [String] {
        var spaced = ""
        var last: Character?
        for c in text {
            if let last, (last.isLowercase && c.isUppercase) || (last.isLetter && c.isNumber) || (last.isNumber && c.isLetter) {
                spaced.append(" ")
            }
            spaced.append(c)
            last = c
        }
        return spaced.lowercased()
            .replacingOccurrences(of: "ø", with: "o").replacingOccurrences(of: "æ", with: "ae")
            .replacingOccurrences(of: "å", with: "a").replacingOccurrences(of: "ß", with: "ss")
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "en"))
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    public static func normalized(_ text: String) -> String { split(text).joined(separator: " ") }
}

public enum Identifier {
    /// Words that can sit around a phrase without changing what it asks for.
    static let around: Set<String> = [
        "your", "my", "the", "a", "an", "enter", "type", "please", "what", "whats", "is", "s", "required", "optional",
        "din", "dit", "dine", "indtast", "skriv", "valgfri", "pakraevet", "ihre", "ihr", "deine", "votre",
        "work", "business", "company", "private", "personal", "home", "office", "primary", "main", "contact",
        "billing", "shipping", "delivery", "invoice", "mailing", "customer", "user", "account", "applicant", "client",
        "confirm", "repeat", "again", "current", "arbejds", "privat", "faktura", "levering", "gentag",
        "field", "input", "txt", "text", "form", "box", "control", "id", "new", "edit", "signup", "register", "checkout",
    ]
    /// Words that say nothing about a field when they are all its id has.
    static let empty: Set<String> = [
        "field", "input", "txt", "text", "form", "box", "control", "id", "textbox", "textarea", "react", "aria", "mui",
        "radix", "headlessui", "ember", "r", "el", "element", "item", "select", "dropdown", "ctl", "undefined", "null",
    ]
    private static let phrases: [(kind: Kind, words: [String])] = Kind.allCases.flatMap { kind in
        kind.phrases.map { (kind, $0.components(separatedBy: " ")) }
    }
    private static let refusals: [(refusal: Refusal, words: [String])] = Refusal.all.flatMap { refusal in
        refusal.phrases.map { (refusal, $0.components(separatedBy: " ")) }
    }

    public static func identify(_ field: FormField) -> Identity {
        if field.control == .dateParts {
            let heading = clean(field.label)
            let words = Words.split(field.domID)
            let isBirth = !Set(words).isDisjoint(with: ["dob", "birth", "birthday", "birthdate", "fodsel", "fodselsdag", "geburt"])
            let kind = kind(of: heading) ?? (heading.isEmpty && isBirth ? .birthday : nil)
            let name = heading.isEmpty ? kind?.name ?? "Date" : sentenceCase(heading)
            return Identity(kind: kind, name: name, isNamed: kind != nil || !heading.isEmpty, key: "date:" + Words.normalized(name))
        }
        let label = clean(field.label)
        let placeholder = clean(field.placeholder)
        let nearby = field.nearby.count <= 48 ? clean(field.nearby) : ""
        let idWords = Words.split(field.domID).filter { !$0.allSatisfy(\.isNumber) }
        let idSpeaks = isReadable(field.domID) && !idWords.allSatisfy(empty.contains)

        let example = isExample(placeholder)
        let named = [label, example ? "" : placeholder, nearby, idSpeaks ? idWords.joined(separator: " ") : ""]
            .first { !$0.isEmpty }
        let name = named.map(sentenceCase)
        let steady = !label.isEmpty ? "label:" + Words.normalized(label)
            : idSpeaks ? "id:" + field.domID
            : name.map { "name:" + Words.normalized($0) } ?? "position:\(field.id)"

        var result = Identity(kind: nil, name: name ?? "Unnamed field", isNamed: name != nil, key: steady)
        result.refusal = refusal(field, texts: [label, placeholder, idSpeaks ? field.domID : "", label.isEmpty ? nearby : ""])
        if result.refusal != nil { return result }

        if let kind = kind(of: label) ?? (example ? exampleKind(placeholder) : kind(of: placeholder)) {
            result.kind = kind
        } else {
            // The label did not settle it, so an id counts only when it is specific.
            let fromID = idSpeaks ? kind(of: field.domID) : nil
            if let fromID, label.isEmpty || !fromID.isVague {
                result.kind = fromID
            } else if label.isEmpty, placeholder.isEmpty || example {
                result.kind = kind(of: nearby)
            }
        }
        return result
    }

    /// The kind whose phrase, plus harmless words around it, is all the text says.
    public static func kind(of text: String) -> Kind? {
        let words = Words.split(text)
        guard !words.isEmpty, words.count <= 8 else { return nil }
        var best: (kind: Kind, length: Int)?
        for (kind, phrase) in phrases where phrase.count > (best?.length ?? 0) {
            guard let at = position(of: phrase, in: words) else { continue }
            let rest = words[..<at] + words[(at + phrase.count)...]
            if rest.allSatisfy({ around.contains($0) || $0.allSatisfy(\.isNumber) }) { best = (kind, phrase.count) }
        }
        return best?.kind
    }

    static func refusal(_ field: FormField, texts: [String]) -> Refusal? {
        if field.isSecure { return .password }
        for text in texts {
            let words = Words.split(text)
            if let hit = refusals.first(where: { position(of: $0.words, in: words) != nil }) { return hit.refusal }
            if words == ["cc"] { return .card }
        }
        return refusal(value: field.entered)
    }

    /// Catches a card or CPR number typed into a field that doesn't say so.
    public static func refusal(value: String) -> Refusal? {
        if value.range(of: #"^\d{6}-\d{4}$"#, options: .regularExpression) != nil { return .nationalID }
        let digits = value.filter { $0 != " " && $0 != "-" }
        guard (14...19).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let first = digits.first, "3456".contains(first) else { return nil }
        let sum = digits.reversed().enumerated().reduce(0) { sum, pair in
            let n = pair.element.wholeNumberValue! * (pair.offset % 2 == 1 ? 2 : 1)
            return sum + (n > 9 ? n - 9 : n)
        }
        return sum % 10 == 0 ? .card : nil
    }

    private static func position(of phrase: [String], in words: [String]) -> Int? {
        guard words.count >= phrase.count else { return nil }
        return (0...(words.count - phrase.count)).first { Array(words[$0..<($0 + phrase.count)]) == phrase }
    }

    static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " *:…").union(.whitespacesAndNewlines))
    }

    /// Placeholders that show a sample answer, not a name: "jane@example.com", "+45 12 34 56 78".
    private static func isExample(_ text: String) -> Bool {
        exampleKind(text) != nil || text.range(of: #"^(e\.?g\.?|f\.?eks\.?|z\.?b\.?)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            || (!text.isEmpty && !text.contains(where: \.isLetter))
    }

    private static func exampleKind(_ text: String) -> Kind? {
        if text.range(of: #"\S+@\S+\.\S+"#, options: .regularExpression) != nil { return .email }
        if text.range(of: #"^\+\d[\d\s()-]{5,}$"#, options: .regularExpression) != nil { return .phone }
        if text.range(of: #"^(https?://|www\.)"#, options: .regularExpression) != nil { return .website }
        return nil
    }

    /// Generated ids such as ":r1f:" or "a8f3e91c22" change between visits and mean nothing.
    private static func isReadable(_ id: String) -> Bool {
        guard !id.isEmpty, !id.contains(":"), id.contains(where: \.isLetter) else { return false }
        let digits = id.filter(\.isNumber).count
        return digits <= 3 || Double(digits) / Double(id.count) < 0.3
    }

    private static func sentenceCase(_ text: String) -> String {
        let short = text.count > 60 ? String(text.prefix(58)) + "…" : text
        return short.prefix(1).uppercased() + short.dropFirst()
    }
}
