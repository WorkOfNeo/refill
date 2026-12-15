import CoreGraphics
import Foundation

/// One control as the browser reports it, in page order.
public struct RawControl: Equatable, Sendable {
    public enum Shape: Equatable, Sendable {
        case text, multiline, secure, number, menu, combo, radio, date
        /// Something to point out, not to fill: "slider".
        case other(String)
    }

    public var id: Int
    public var shape: Shape
    public var label = ""
    public var placeholder = ""
    public var domID = ""
    /// Texts between the previous control and this one, and the first one after it.
    public var before: [String] = []
    public var after = ""
    /// The name of the fieldset or radio group around it.
    public var group = ""
    public var value = ""
    public var isOn = false
    public var frame = CGRect.zero

    public init(id: Int, shape: Shape, label: String = "", placeholder: String = "", domID: String = "", before: [String] = [],
                after: String = "", group: String = "", value: String = "", isOn: Bool = false) {
        self.id = id; self.shape = shape; self.label = label; self.placeholder = placeholder; self.domID = domID
        self.before = before; self.after = after; self.group = group; self.value = value; self.isOn = isOn
    }
}

/// Turns controls into questions: radio buttons become one choice, and day, month and year become one date.
public enum FormBuilder {
    public static func fields(_ raws: [RawControl]) -> (fields: [FormField], skipped: [String]) {
        var fields: [FormField] = []
        var skipped: [String] = []
        var at = 0
        while at < raws.count {
            let raw = raws[at]
            if raw.shape == .radio {
                let run = radioRun(raws[at...])
                fields.append(options(run))
                at += run.count
            } else if let date = dateParts(raws[at...]) {
                fields.append(date)
                at += 3
            } else if case .other(let what) = raw.shape {
                let name = Identifier.clean(raw.label.isEmpty ? raw.before.last ?? "" : raw.label)
                skipped.append(name.isEmpty ? what : "\(name.prefix(40)) (\(what))")
                at += 1
            } else {
                fields.append(single(raw))
                at += 1
            }
        }
        return (fields, skipped)
    }

    private static func single(_ raw: RawControl) -> FormField {
        let control: FormField.Control = switch raw.shape {
        case .multiline: .multiline
        case .number: .number
        case .menu: .choice
        case .combo: .combo
        case .date: .date
        default: .text
        }
        var label = raw.label
        // A page-built menu often reads its current value out as part of its name.
        if control == .combo, !raw.value.isEmpty, label.hasSuffix(raw.value) { label = String(label.dropLast(raw.value.count)) }
        return FormField(id: raw.id, control: control, label: label, placeholder: raw.placeholder, domID: raw.domID,
                         nearby: raw.before.last ?? "", value: raw.value, isSecure: raw.shape == .secure, frame: raw.frame)
    }

    private static func radioRun(_ raws: ArraySlice<RawControl>) -> [RawControl] {
        var run = [raws.first!]
        for raw in raws.dropFirst() {
            let titles = Set((run + [raw]).map { Words.normalized(title($0)) })
            let isSameQuestion = raw.shape == .radio && raw.group == run[0].group && titles.count == run.count + 1
                && raw.before.allSatisfy { titles.contains(Words.normalized($0)) }
            guard isSameQuestion else { break }
            run.append(raw)
        }
        return run
    }

    private static func title(_ raw: RawControl) -> String { raw.label.isEmpty ? raw.after : raw.label }

    private static func options(_ run: [RawControl]) -> FormField {
        let titles = Set(run.map { Words.normalized(title($0)) })
        let heading = run[0].before.last { !titles.contains(Words.normalized($0)) } ?? run[0].group
        var field = FormField(id: run[0].id, control: .options, label: heading, domID: run[0].domID,
                              value: run.first(where: \.isOn).map(title) ?? "",
                              frame: run.dropFirst().reduce(run[0].frame) { $0.union($1.frame) })
        field.options = run.map { .init(id: $0.id, title: title($0)) }
        return field
    }

    private static func dateParts(_ raws: ArraySlice<RawControl>) -> FormField? {
        let three = Array(raws.prefix(3))
        guard three.count == 3, three.allSatisfy({ [.text, .number, .menu].contains($0.shape) }) else { return nil }
        let parts = three.compactMap { raw in part(raw).map { ($0, raw) } }
        guard parts.count == 3, Set(parts.map(\.0)).count == 3 else { return nil }
        let first = three[0]
        let heading = first.before.last { DatePart.named(in: $0) == nil } ?? first.group
        var field = FormField(id: first.id, control: .dateParts, label: heading, domID: first.domID,
                              frame: three.dropFirst().reduce(first.frame) { $0.union($1.frame) })
        field.parts = parts.map { .init(part: $0.0, id: $0.1.id, isMenu: $0.1.shape == .menu, placeholder: $0.1.placeholder, value: $0.1.value) }
        return field
    }

    private static func part(_ raw: RawControl) -> DatePart? {
        if let part = DatePart.named(in: raw.label) ?? DatePart.named(in: raw.placeholder) { return part }
        guard raw.label.isEmpty else { return nil }
        if Words.split(raw.after).count == 1, let part = DatePart.named(in: raw.after) { return part }
        return DatePart.named(in: raw.domID)
    }
}
