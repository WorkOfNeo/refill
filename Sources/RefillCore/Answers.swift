import Foundation

/// Finds the option that means the same as a saved value, also when the page is in another language.
public enum Answers {
    private static let languages = ["en", "da", "de", "sv", "nb", "fr", "es", "it", "nl", "pt", "fi", "pl"]

    static func isPrompt(_ text: String) -> Bool {
        guard let first = Words.split(text).first else { return true }
        return ["choose", "select", "please", "pick", "vaelg", "wahlen", "bitte", "choisir", "seleccione", "velg", "valj"].contains(first)
    }

    /// Everything the saved value may be called, the value itself first.
    public static func names(for value: String, kind: Kind?) -> [String] {
        let word = Words.normalized(value)
        switch kind {
        case .country, .nationality:
            guard let code = regions[word] else { return [value] }
            return [value] + countryNames(code) + [code]
        case .gender:
            return [value] + (genders.first { $0.contains(word) } ?? []).filter { $0 != word }
        default:
            return [value]
        }
    }

    /// An exact match under any name, else an option that starts with one, such as "Denmark (+45)".
    public static func match(_ names: [String], in options: [String]) -> Int? {
        let options = options.map(Words.normalized)
        let names = names.map(Words.normalized).filter { !$0.isEmpty }
        for name in names { if let at = options.firstIndex(of: name) { return at } }
        for name in names where name.count > 3 { if let at = options.firstIndex(where: { $0.hasPrefix(name + " ") }) { return at } }
        return nil
    }

    static func number(_ text: String, _ part: DatePart) -> Int? {
        let text = text.trimmingCharacters(in: .whitespaces)
        if let number = Int(text) { return number }
        guard part == .month else { return nil }
        return (1...12).first { months[$0 - 1].contains(Words.normalized(text)) }
    }

    static func names(of part: DatePart, _ iso: String) -> [String] {
        guard let (year, month, day) = Dates.split(iso) else { return [] }
        switch part {
        case .day: return ["\(day)", String(format: "%02d", day)]
        case .month: return ["\(month)", String(format: "%02d", month)] + months[month - 1].sorted { $0.count > $1.count }
        case .year: return ["\(year)"]
        }
    }

    private static let genders: [[String]] = [
        ["male", "mand", "man", "m", "herre", "herr", "mr", "mann", "mannlich", "homme", "hombre", "masculin"],
        ["female", "kvinde", "woman", "f", "k", "w", "frau", "weiblich", "kvinna", "kvinne", "femme", "mujer", "feminin"],
        ["other", "andet", "x", "divers", "non binary", "nonbinary", "ikke binaer", "annet", "annat", "autre", "otro"],
    ]

    private static let months: [Set<String>] = (0..<12).map { month in
        Set(languages.flatMap { language -> [String] in
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = Locale(identifier: language)
            return [calendar.standaloneMonthSymbols, calendar.monthSymbols, calendar.shortStandaloneMonthSymbols, calendar.shortMonthSymbols]
                .map { Words.normalized($0[month]) }
        })
    }

    private static func countryNames(_ code: String) -> [String] {
        languages.compactMap { Locale(identifier: $0).localizedString(forRegionCode: code) }
    }

    private static let regions: [String: String] = {
        var result = ["usa": "US", "united states of america": "US", "uk": "GB", "great britain": "GB", "england": "GB", "holland": "NL"]
        for region in Locale.Region.isoRegions where region.identifier.count == 2 {
            let code = region.identifier
            result[code.lowercased()] = code
            for name in countryNames(code) { result[Words.normalized(name)] = result[Words.normalized(name)] ?? code }
        }
        return result
    }()
}

/// One thing to do on the page to answer a field.
public enum Step: Equatable, Sendable {
    case write(Int, String)
    /// Choose the option with one of these names from a browser menu, or from one the page builds.
    case pick(Int, [String])
    case open(Int, [String])
    case press(Int)
    case date(Int, String)

    public var id: Int {
        switch self { case .write(let id, _), .pick(let id, _), .open(let id, _), .press(let id), .date(let id, _): id }
    }
}

extension FormField {
    /// How to enter a saved value here. Empty when the field can't hold it, such as a menu without that option.
    public func steps(for value: String, kind: Kind?) -> [Step] {
        let names = Answers.names(for: value, kind: kind)
        let isDate = Dates.split(value) != nil
        switch control {
        case .text where isDate && kind == .birthday: return [.write(id, Dates.write(value, pattern: placeholder))]
        case .text, .multiline, .number: return [.write(id, value)]
        case .choice: return [.pick(id, names)]
        case .combo: return [.open(id, names)]
        case .options: return Answers.match(names, in: options.map(\.title)).map { [.press(options[$0].id)] } ?? []
        case .date: return isDate ? [.date(id, value)] : []
        case .dateParts:
            guard isDate else { return [] }
            return parts.map { part in
                let names = Answers.names(of: part.part, value)
                if part.isMenu { return .pick(part.id, names) }
                return .write(part.id, part.placeholder.count == 2 && names.count > 1 ? names[1] : names[0])
            }
        }
    }

    /// Puts back what was there before. A radio button can't be unpressed, so an empty group stays answered.
    public var undoSteps: [Step] {
        switch control {
        case .text, .multiline, .number: [.write(id, value)]
        case .choice: value.isEmpty ? [] : [.pick(id, [value])]
        case .options: options.first { $0.title == value }.map { [.press($0.id)] } ?? []
        case .dateParts: parts.compactMap { $0.isMenu ? ($0.value.isEmpty ? nil : .pick($0.id, [$0.value])) : .write($0.id, $0.value) }
        case .combo, .date: []
        }
    }
}
