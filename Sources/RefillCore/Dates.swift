import Foundation

public enum DatePart: String, CaseIterable, Sendable {
    case day, month, year

    private var words: Set<String> {
        switch self {
        case .day: ["day", "dag", "dd", "d", "tag", "jour", "dia", "tt", "jj"]
        case .month: ["month", "maned", "maaned", "mnd", "mm", "m", "monat", "mois", "mes", "manad"]
        case .year: ["year", "ar", "aar", "yyyy", "yy", "y", "jahr", "annee", "ano", "aaaa", "jjjj"]
        }
    }

    /// The part a short label names: "Dag", "Birth month", "MM". Nil when it names none, or more than one.
    static func named(in text: String) -> DatePart? {
        let tokens = Set(Words.split(text))
        guard !tokens.isEmpty, tokens.count <= 4 else { return nil }
        let hits = allCases.filter { !$0.words.isDisjoint(with: tokens) }
        return hits.count == 1 ? hits[0] : nil
    }
}

public enum Dates {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    public static func iso(year: Int, month: Int, day: Int) -> String? {
        let parts = DateComponents(calendar: calendar, year: year, month: month, day: day)
        guard year > 999, parts.isValidDate else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    public static func split(_ iso: String) -> (year: Int, month: Int, day: Int)? {
        let parts = iso.split(separator: "-").map(String.init)
        guard iso.count == 10, parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              self.iso(year: y, month: m, day: d) == iso else { return nil }
        return (y, m, d)
    }

    /// Reads "21-06-1985", "6/21/1985" or "1985.6.21". The field's own pattern settles which number is the month.
    public static func parse(_ text: String, pattern: String = "", locale: Locale = .current) -> String? {
        let numbers = text.split { !$0.isNumber }.compactMap { Int($0) }
        guard numbers.count == 3, !text.contains(where: \.isLetter) else { return nil }
        if numbers[0] > 999 { return iso(year: numbers[0], month: numbers[1], day: numbers[2]) }
        let monthFirst = order(pattern, locale).first == .month
        return iso(year: numbers[2], month: numbers[monthFirst ? 0 : 1], day: numbers[monthFirst ? 1 : 0])
            ?? iso(year: numbers[2], month: numbers[monthFirst ? 1 : 0], day: numbers[monthFirst ? 0 : 1])
    }

    /// Writes the date the way the field asks for it ("DD/MM/YYYY"), or as is usual where the person lives.
    public static func write(_ iso: String, pattern: String = "", locale: Locale = .current) -> String {
        guard let (year, month, day) = split(iso) else { return iso }
        let order = order(pattern, locale)
        let mark = isPattern(pattern) ? pattern.first { !$0.isLetter }.map(String.init) ?? "-" : localMark(locale)
        return order.map { part in
            switch part {
            case .day: String(format: "%02d", day)
            case .month: String(format: "%02d", month)
            case .year: String(year)
            }
        }.joined(separator: mark)
    }

    /// For showing: "21 June 1985".
    public static func spoken(_ iso: String, locale: Locale = .current) -> String? {
        guard let (year, month, day) = split(iso),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        return date.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
    }

    private static func patternParts(_ pattern: String) -> [DatePart] {
        pattern.split { !$0.isLetter }.compactMap { DatePart.named(in: String($0)) }
    }

    private static func isPattern(_ pattern: String) -> Bool { Set(patternParts(pattern)).count == 3 }

    private static func order(_ pattern: String, _ locale: Locale) -> [DatePart] {
        if isPattern(pattern) { return patternParts(pattern) }
        let local = DateFormatter.dateFormat(fromTemplate: "ddMMyyyy", options: 0, locale: locale) ?? "dd-MM-yyyy"
        return patternParts(local).count == 3 ? patternParts(local) : [.day, .month, .year]
    }

    private static func localMark(_ locale: Locale) -> String {
        DateFormatter.dateFormat(fromTemplate: "ddMMyyyy", options: 0, locale: locale)?.first { !$0.isLetter }.map(String.init) ?? "-"
    }
}
