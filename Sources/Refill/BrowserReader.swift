import AppKit
import ApplicationServices
import RefillCore

/// The form in front of the person.
struct Page {
    var pid: pid_t
    var host: String
    var fields: [FormField]
    /// Sites of fields that sit in a frame from somewhere else.
    var foreignHosts: [Int: String]
    /// Controls that were found but can't be filled, so nothing is missed silently.
    var skipped: [String] = []
}

/// A form that is being watched, as it is right now.
struct Glance {
    var fields: [FormField]
    /// False when the form has left the page.
    var isThere: Bool
    /// False when another tab, window or page is in front of it.
    var isInFront: Bool
}

enum ReadProblem: Error, Equatable {
    case notABrowser(String)
    case noPage
    case noFields(host: String)
}

/// Reads and fills web forms through macOS Accessibility, so no browser extension is needed.
/// Every Accessibility call runs on one queue because a busy page can take a while to answer.
final class BrowserReader: @unchecked Sendable {
    private let queue = DispatchQueue(label: "refill.accessibility", qos: .userInitiated)
    private var elements: [Int: AXUIElement] = [:]
    private var page: AXUIElement?
    private var controls: [RawControl] = []
    private var address: URL?
    private var pid: pid_t = 0
    private var isSafari = false

    @MainActor
    static func browserInFront() -> Result<NSRunningApplication, ReadProblem> {
        guard let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier else { return .failure(.noPage) }
        return isBrowser(id) ? .success(app) : .failure(.notABrowser(app.localizedName ?? "This app"))
    }

    /// Anything that can open web links counts, and so do web apps Safari puts in the Dock.
    @MainActor
    private static func isBrowser(_ id: String) -> Bool {
        if id.hasPrefix("com.apple.Safari.WebApp") || id.hasPrefix("com.google.Chrome.app.") { return true }
        return NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!)
            .contains { Bundle(url: $0)?.bundleIdentifier == id }
    }

    func read(pid: pid_t) async -> Result<Page, ReadProblem> { await run { $0.readNow(pid: pid) } }

    /// Reads the same form again, leaving out the fields in `ignored`. Passwords are never read.
    func glance(ignoring ignored: Set<Int>) async -> Glance { await run { $0.glanceNow(ignored) } }

    /// Where the field is now; the page may have scrolled since it was read.
    func frame(of id: Int) async -> CGRect? { await run { $0.elements[id].flatMap(Self.frame) } }

    /// Does one step through Accessibility. Dates always return false: they have to be typed.
    func perform(_ step: Step) async -> Bool { await run { $0.performNow(step) } }

    /// For controls that ignore a value set from outside. The browser must have the keyboard.
    func type(_ step: Step) async -> Bool { await run { $0.typeNow(step) } }

    private func run<T>(_ work: @escaping (BrowserReader) -> T) async -> T {
        await withCheckedContinuation { done in queue.async { done.resume(returning: work(self)) } }
    }

    // MARK: Reading

    private func readNow(pid: pid_t) -> Result<Page, ReadProblem> {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.5)
        self.pid = pid
        elements = [:]
        controls = []

        var result: Page?
        // Chromium builds its accessibility tree only when asked, and the first time after a start that takes
        // two to three seconds. A page that is there but has no form gets one more second to finish loading.
        var isAsked = false
        var deadline = Date(timeIntervalSinceNow: 6)
        while true {
            if let window: AXUIElement = Self.value(app, kAXFocusedWindowAttribute) ?? Self.value(app, kAXMainWindowAttribute) {
                let hadPage = result != nil
                result = scan(window, pid: pid) ?? result
                if let result, !result.fields.isEmpty { return .success(result) }
                if result != nil, !hadPage { deadline = min(deadline, Date(timeIntervalSinceNow: 1)) }
            }
            if !isAsked { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue); isAsked = true }
            guard Date() < deadline else { break }
            Thread.sleep(forTimeInterval: 0.15)
        }
        guard let result else { return .failure(.noPage) }
        return .failure(.noFields(host: result.host))
    }

    private func glanceNow(_ ignored: Set<Int>) -> Glance {
        var gone = 0
        var now = controls
        for at in now.indices {
            guard let element = elements[now[at].id] else { continue }
            var role: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) != .success { gone += 1; continue }
            if now[at].shape == .secure || ignored.contains(now[at].id) { continue }
            let value = Self.text(element)
            now[at].value = value == now[at].placeholder ? "" : value
            if now[at].shape == .radio { now[at].isOn = value == "1" }
        }
        let app = AXUIElementCreateApplication(pid)
        let window: AXUIElement? = Self.value(app, kAXFocusedWindowAttribute) ?? Self.value(app, kAXMainWindowAttribute)
        let front = window.flatMap(webArea)
        return Glance(fields: FormBuilder.fields(now).fields, isThere: gone * 2 < max(now.count, 1),
                      isInFront: front.map { Self.url(of: $0) == address } ?? false)
    }

    private func scan(_ window: AXUIElement, pid: pid_t) -> Page? {
        guard let area = webArea(in: window) else { return nil }
        let host = Self.host(of: area)
        let areaFrame = Self.frame(of: area) ?? .infinite
        isSafari = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier?.hasPrefix("com.apple.Safari") ?? false
        var raws: [RawControl] = []
        var found: [Int: AXUIElement] = [:]
        var sites: [Int: String] = [:]
        var texts: [String] = []
        var tickBoxes = 0
        var visited = 0
        let deadline = Date(timeIntervalSinceNow: 3)

        func walk(_ element: AXUIElement, site: String, group: String, inside: CGRect) {
            visited += 1
            guard visited < 15_000, visited % 64 != 0 || Date() < deadline else { return }
            let parts = Self.values(element, [kAXRoleAttribute, kAXSubroleAttribute, kAXChildrenAttribute])
            let role = parts[0] as? String ?? ""
            let subrole = parts[1] as? String ?? ""
            if role == kAXStaticTextRole {
                if let text: String = Self.value(element, kAXValueAttribute), text.contains(where: \.isLetter) {
                    if texts.isEmpty, !raws.isEmpty { raws[raws.count - 1].after = text }
                    texts = texts.suffix(3) + [text]
                }
                return
            }
            if role == kAXCheckBoxRole { tickBoxes += 1; return }
            if let shape = Self.shape(element, role: role, subrole: subrole, isSafari: isSafari) {
                if let frame = Self.frame(of: element), shape == .radio || Self.canBeSeen(frame, inside: inside),
                   var raw = control(element, shape: shape) {
                    raw.id = raws.count
                    raw.frame = frame
                    raw.before = texts
                    raw.group = group
                    raws.append(raw)
                    found[raw.id] = element
                    if !Self.related(site, host) { sites[raw.id] = site }
                    texts = []
                }
                return
            }
            var group = group, site = site, inside = inside
            if role == "AXWebArea" {
                let here = Self.host(of: element)
                if !here.isEmpty { site = here }
                if let frame = Self.frame(of: element), frame.width > 0 { inside = frame }
            } else if role == kAXRadioGroupRole || subrole == "AXFieldset" {
                group = Self.value(element, kAXTitleAttribute) ?? ""
                if group.isEmpty { group = Self.value(element, kAXDescriptionAttribute) ?? "" }
            }
            for child in parts[2] as? [AXUIElement] ?? [] { walk(child, site: site, group: group, inside: inside) }
        }
        walk(area, site: host, group: "", inside: areaFrame)
        elements = found
        page = area
        controls = raws
        address = Self.url(of: area)
        var (fields, skipped) = FormBuilder.fields(raws)
        if tickBoxes > 0 { skipped.append(tickBoxes == 1 ? "1 tick box" : "\(tickBoxes) tick boxes") }
        return Page(pid: pid, host: host, fields: fields, foreignHosts: sites, skipped: skipped)
    }

    private static func shape(_ element: AXUIElement, role: String, subrole: String, isSafari: Bool) -> RawControl.Shape? {
        switch role {
        case kAXTextFieldRole where subrole == kAXSearchFieldSubrole: return nil
        case kAXTextFieldRole: return subrole == kAXSecureTextFieldSubrole ? .secure : .text
        case kAXTextAreaRole: return .multiline
        case kAXIncrementorRole: return .number
        case kAXRadioButtonRole: return subrole == "AXTabButton" ? nil : .radio
        case kAXComboBoxRole: return .combo
        case "AXDateField": return .date
        case "AXTimeField": return .other("time")
        case "AXDateTimeArea": return .other("date picker")   // Safari's
        case kAXSliderRole: return .other("slider")
        case kAXColorWellRole: return .other("colour")
        case kAXPopUpButtonRole:
            // Site menus share this role. They say they open a "menu"; a list to choose from says "listbox".
            // A browser menu has a value that can be set in Chrome, and in Safari says nothing at all.
            let opens: String = value(element, "AXPopupValue") ?? ""
            if opens == "listbox" { return .combo }
            if isSettable(element) { return .menu }
            let hasPopup: Bool = value(element, "AXHasPopup") ?? value(element, "AXHasPopUp") ?? false
            return isSafari && !hasPopup && opens != "menu" ? .menu : nil
        default: return nil
        }
    }

    /// Hidden fields are how a page tricks autofill into giving away more than you see. Fields that are only
    /// scrolled out of view are cut off at the top or bottom edge, and get a second look before they are filled.
    private static func canBeSeen(_ frame: CGRect, inside area: CGRect) -> Bool {
        guard frame.width >= 16, frame.maxX > area.minX, frame.minX < area.maxX else { return false }
        return frame.height >= 8 || isScrolledAway(frame, inside: area)
    }

    private static func isScrolledAway(_ frame: CGRect, inside area: CGRect) -> Bool {
        frame.height < 8 && (frame.maxY >= area.maxY - 8 || frame.minY <= area.minY + 8)
    }

    /// The largest page in the window, so docked developer tools or a side panel don't win.
    private func webArea(in window: AXUIElement) -> AXUIElement? {
        var level = [window]
        var best: (element: AXUIElement, size: CGFloat)?
        var visited = 0
        while !level.isEmpty, visited < 2_500 {
            var next: [AXUIElement] = []
            for element in level {
                visited += 1
                let parts = Self.values(element, [kAXRoleAttribute, kAXChildrenAttribute])
                if parts[0] as? String == "AXWebArea" {
                    let frame = Self.frame(of: element) ?? .zero
                    let size = max(frame.width * frame.height, 1)
                    if Self.isWebPage(element), size > best?.size ?? 0 { best = (element, size) }
                } else {
                    next += parts[1] as? [AXUIElement] ?? []
                }
            }
            level = next
        }
        return best?.element
    }

    private func control(_ element: AXUIElement, shape: RawControl.Shape) -> RawControl? {
        let parts = Self.values(element, [kAXTitleAttribute, kAXDescriptionAttribute, "AXPlaceholderValue", "AXDOMIdentifier", kAXEnabledAttribute])
        if parts[4] as? Bool == false { return nil }
        if [.text, .multiline, .number].contains(shape), !Self.isSettable(element) { return nil }
        func text(_ index: Int) -> String { (parts[index] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        var raw = RawControl(id: 0, shape: shape, label: text(0), placeholder: text(2), domID: text(3))
        if raw.label.isEmpty, let title: AXUIElement = Self.value(element, kAXTitleUIElementAttribute) { raw.label = Self.spokenText(title) }
        if raw.label.isEmpty { raw.label = text(1) }
        if raw.label == raw.placeholder { raw.label = "" }
        if shape == .secure { return raw }   // a password is never read
        raw.value = Self.text(element)
        if raw.value == raw.placeholder { raw.value = "" }
        if shape == .menu, raw.label == raw.value { raw.label = "" }
        if shape == .radio { raw.isOn = raw.value == "1" }
        return raw
    }

    // MARK: Filling

    private func performNow(_ step: Step) -> Bool {
        guard let element = elements[step.id] else { return false }
        switch step {
        case .write(_, let text):
            if Self.text(element) == text { return true }
            guard comesIntoView(element) else { return false }
            // Safari ignores a value for a field that has no focus.
            if isSafari {
                guard focus(element) else { return false }
            }
            AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, text as CFString)
            return settles { Self.same(Self.text(element), text) }
        case .pick(_, let names): return pick(names, in: element)
        case .open(_, let names): return openAndChoose(names, in: element)
        case .press:
            if Self.text(element) == "1" { return true }
            AXUIElementPerformAction(element, kAXPressAction as CFString)
            return settles { Self.text(element) == "1" }
        case .date: return false
        }
    }

    /// A field that was out of view when the page was read is scrolled to and measured before it gets anything.
    private func comesIntoView(_ element: AXUIElement) -> Bool {
        func isVisible() -> Bool { Self.frame(of: element).map { $0.width >= 16 && $0.height >= 8 } ?? false }
        if isVisible() { return true }
        AXUIElementPerformAction(element, "AXScrollToVisible" as CFString)
        return settles(isVisible)
    }

    /// Opens a browser menu and presses the option, as a person would. Chrome ignores a value set directly.
    private func pick(_ names: [String], in element: AXUIElement) -> Bool {
        func isPicked() -> Bool { Answers.match(names, in: [Self.text(element)]) != nil }
        // Pressing the option that is already chosen can clear the menu.
        if isPicked() { return true }
        guard comesIntoView(element) else { return false }
        for _ in 0..<2 {
            AXUIElementPerformAction(element, kAXPressAction as CFString)
            for _ in 0..<12 {
                Thread.sleep(forTimeInterval: 0.05)
                let items = Self.descendants(of: element) { $0 == kAXMenuItemRole }
                // A closed menu still lists its current option, so one item means it has not opened.
                guard items.count > 1 else { continue }
                let titles = items.map(Self.spokenName)
                if let at = Answers.match(names, in: titles) {
                    AXUIElementPerformAction(items[at], kAXPressAction as CFString)
                    return settles(isPicked)
                }
                AXUIElementPerformAction(items[0], kAXCancelAction as CFString)
                return false
            }
        }
        return false
    }

    /// For menus the page builds itself: open it, then press the matching text that was not there before.
    private func openAndChoose(_ names: [String], in element: AXUIElement) -> Bool {
        func matches() -> [AXUIElement] {
            guard let page else { return [] }
            return Self.descendants(of: page) { [kAXStaticTextRole, kAXMenuItemRole, kAXButtonRole, kAXGroupRole, kAXCellRole].contains($0) }
                .filter { Answers.match(names, in: [Self.spokenName($0)]) != nil }
        }
        if Answers.match(names, in: [Self.text(element)]) != nil { return true }
        guard comesIntoView(element) else { return false }
        let already = matches()
        func chooseNew() -> Bool {
            for _ in 0..<10 {
                Thread.sleep(forTimeInterval: 0.06)
                if let option = matches().first(where: { match in !already.contains { CFEqual($0, match) } }) {
                    return AXUIElementPerformAction(option, kAXPressAction as CFString) == .success
                }
            }
            return false
        }
        AXUIElementPerformAction(element, kAXPressAction as CFString)
        if chooseNew() { return true }
        // Some only list options once there is text to search for.
        guard let role: String = Self.value(element, kAXRoleAttribute), role == kAXComboBoxRole, Self.isSettable(element) else { return false }
        AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, names[0] as CFString)
        return chooseNew() || settles { Self.same(Self.text(element), names[0]) }
    }

    private func typeNow(_ step: Step) -> Bool {
        guard let element = elements[step.id], comesIntoView(element) else { return false }
        switch step {
        case .write(_, let text):
            guard focus(element) else { return false }
            press(0, flags: .maskCommand)   // ⌘A
            Thread.sleep(forTimeInterval: 0.03)
            type(text)
            return settles { Self.same(Self.text(element), text) }
        case .date(_, let iso):
            guard let date = Dates.split(iso) else { return false }
            // Day, month and year are separate inputs inside the picker. The largest value each accepts tells them apart.
            for _ in 0..<3 {
                for part in Self.descendants(of: element, where: { $0 == kAXIncrementorRole }) {
                    let limit = Self.number(part, kAXMaxValueAttribute)
                    guard limit > 0, focus(part) else { return false }
                    type(limit <= 12 ? String(format: "%02d", date.month) : limit <= 31 ? String(format: "%02d", date.day) : String(date.year))
                    Thread.sleep(forTimeInterval: 0.05)
                }
                if settles({ Self.text(element).hasPrefix(iso) }) { return true }
            }
            return false
        case .pick(_, let names):
            // With the closed menu focused, typing jumps to an option. It may be the wrong one, so check, and put it back.
            let original = Self.text(element)
            guard focus(element) else { return false }
            var tried = Set<String>()
            for name in names where tried.count < 4 && tried.insert(Words.normalized(name)).inserted {
                if tried.count > 1 { Thread.sleep(forTimeInterval: 1.1) }   // until the browser forgets the last word
                type(name)
                if settles({ Answers.match(names, in: [Self.text(element)]) != nil }) { return true }
            }
            if Self.text(element) != original { Thread.sleep(forTimeInterval: 1.1); type(original) }
            return false
        case .open, .press: return false
        }
    }

    private func focus(_ element: AXUIElement) -> Bool {
        AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        guard settles({ Self.value(element, kAXFocusedAttribute) ?? false }) else { return false }
        Thread.sleep(forTimeInterval: 0.06)   // the page moves its own focus slightly after it says so
        return true
    }

    private func type(_ text: String) {
        for character in text where !character.isNewline {
            press(0, unicode: Array(String(character).utf16))
            Thread.sleep(forTimeInterval: 0.006)
        }
    }

    private func press(_ code: CGKeyCode, flags: CGEventFlags = [], unicode: [UniChar] = []) {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
            event.flags = flags
            if !unicode.isEmpty { event.keyboardSetUnicodeString(stringLength: unicode.count, unicodeString: unicode) }
            event.postToPid(pid)
        }
    }

    private func settles(within time: TimeInterval = 0.4, _ isDone: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: time)
        while !isDone() {
            guard Date() < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return true
    }

    /// The page may reformat what it gets ("12345678" to "12 34 56 78"), so only letters and digits are compared.
    private static func same(_ a: String, _ b: String) -> Bool {
        a == b || a.filter { $0.isLetter || $0.isNumber }.lowercased() == b.filter { $0.isLetter || $0.isNumber }.lowercased()
    }

    // MARK: Accessibility values

    private static func value<T>(_ element: AXUIElement, _ name: String) -> T? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success, let result else { return nil }
        if T.self == AXUIElement.self { return CFGetTypeID(result) == AXUIElementGetTypeID() ? (result as! T) : nil }
        return result as? T
    }

    /// Several values in one round trip. Missing ones come back as error values, which no cast accepts.
    private static func values(_ element: AXUIElement, _ names: [String]) -> [Any?] {
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &result) == .success,
              let list = result as? [Any], list.count == names.count else { return Array(repeating: nil, count: names.count) }
        return list
    }

    private static func isSettable(_ element: AXUIElement) -> Bool {
        var settable = DarwinBoolean(false)
        AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable)
        return settable.boolValue
    }

    /// The value as text. Number boxes and radio buttons answer with a number.
    private static func text(_ element: AXUIElement) -> String {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &result) == .success else { return "" }
        return result as? String ?? (result as? NSNumber)?.stringValue ?? ""
    }

    private static func number(_ element: AXUIElement, _ name: String) -> Double {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return 0 }
        return (result as? NSNumber)?.doubleValue ?? (result as? String).flatMap(Double.init) ?? 0
    }

    /// Chrome names a menu option in its value, Safari in its title.
    private static func spokenName(_ element: AXUIElement) -> String {
        let title: String = value(element, kAXTitleAttribute) ?? ""
        return title.isEmpty ? text(element) : title
    }

    private static func descendants(of root: AXUIElement, where isWanted: (String) -> Bool) -> [AXUIElement] {
        var found: [AXUIElement] = []
        var visited = 0
        func walk(_ element: AXUIElement) {
            visited += 1
            guard visited < 8_000 else { return }
            let parts = values(element, [kAXRoleAttribute, kAXChildrenAttribute])
            if let role = parts[0] as? String, isWanted(role) { found.append(element) }
            for child in parts[1] as? [AXUIElement] ?? [] { walk(child) }
        }
        walk(root)
        return found
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let position: AXValue = value(element, kAXPositionAttribute), let size: AXValue = value(element, kAXSizeAttribute) else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(position, .cgPoint, &frame.origin), AXValueGetValue(size, .cgSize, &frame.size) else { return nil }
        return frame
    }

    private static func url(of area: AXUIElement) -> URL? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(area, kAXURLAttribute as CFString, &result) == .success else { return nil }
        return result as? URL ?? (result as? String).flatMap(URL.init(string:))
    }

    private static func isWebPage(_ area: AXUIElement) -> Bool {
        guard let scheme = url(of: area)?.scheme?.lowercased() else { return true }
        return ["http", "https", "file", "about"].contains(scheme)
    }

    private static func host(of area: AXUIElement) -> String {
        guard let url = url(of: area) else { return "" }
        if url.isFileURL { return "local file" }
        let host = url.host()?.lowercased() ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private static func related(_ a: String, _ b: String) -> Bool {
        a == b || a.hasSuffix("." + b) || b.hasSuffix("." + a)
    }

    private static func spokenText(_ element: AXUIElement, depth: Int = 0) -> String {
        if let text: String = value(element, kAXValueAttribute), !text.isEmpty { return text }
        if let text: String = value(element, kAXTitleAttribute), !text.isEmpty { return text }
        guard depth < 3, let children: [AXUIElement] = value(element, kAXChildrenAttribute) else { return "" }
        return children.map { spokenText($0, depth: depth + 1) }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}
