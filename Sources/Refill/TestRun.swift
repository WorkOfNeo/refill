#if REFILL_TESTING
import AppKit
import RefillCore
import SwiftUI

/// Scripted checks for development. They use a made-up vault in memory, never the real one.
///   --e2e <browser pid> <folder>   read, fill and save the open form, and write down what happened
///   --watch <browser pid> <folder>   follow the open form and write down what the save question would show
///   --clicks <folder>              click and hold in the real panel, over a made-up form
///   --live <folder>                show the real panel over the browser in front and press its button
///   --snapshot <folder>            draw each screen to a PNG
@MainActor
enum TestRun {
    private static var keep: [Any] = []

    static func start() -> Bool {
        let args = CommandLine.arguments
        if let at = args.firstIndex(of: "--e2e"), args.count > at + 2, let pid = pid_t(args[at + 1]) {
            run { await e2e(pid: pid, folder: URL(filePath: args[at + 2])) }
            return true
        }
        if let at = args.firstIndex(of: "--watch"), args.count > at + 2, let pid = pid_t(args[at + 1]) {
            run { await watch(pid: pid, folder: URL(filePath: args[at + 2])) }
            return true
        }
        if let at = args.firstIndex(of: "--clicks"), args.count > at + 1 {
            run { await clicks(URL(filePath: args[at + 1])) }
            return true
        }
        if let at = args.firstIndex(of: "--live"), args.count > at + 1 {
            run { await live(URL(filePath: args[at + 1])) }
            return true
        }
        if let at = args.firstIndex(of: "--snapshot"), args.count > at + 1 {
            run { await snapshots(URL(filePath: args[at + 1])) }
            return true
        }
        return false
    }

    private static func run(_ work: @escaping () async -> Void) {
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { await work(); exit(0) }
        NSApplication.shared.run()
    }

    static var sample: Vault {
        var vault = Vault()
        let personal = vault.profiles[0].id
        func save(_ kind: Kind?, _ name: String, _ text: String, _ profile: UUID) {
            vault.save(text, for: Identity(kind: kind, name: name, key: name), host: "", profile: profile)
        }
        let values: [(Kind, String)] = [
            (.firstName, "Ada"), (.lastName, "Lovelace"), (.email, "ada@example.org"), (.phone, "+45 12 34 56 78"),
            (.street, "Sample Street 12"), (.postalCode, "2100"), (.city, "Copenhagen"), (.country, "Denmark"),
            (.nationality, "Denmark"), (.gender, "Male"), (.birthday, "1990-03-04"),
        ]
        for (kind, text) in values { save(kind, kind.name, text, personal) }
        for (name, text) in [("Ankomstdato", "2027-03-04"), ("Sæde", "Vindue"), ("Billettype", "Fleks"), ("Antal kufferter", "2"), ("Bemærkning", "Ring på døren")] {
            save(nil, name, text, personal)
        }
        vault.profiles.append(Profile(name: "Business, home address", choices: vault.profiles[0].choices))
        let home = vault.profiles[1].id
        save(.company, "Company", "Analytical Engines", home)
        save(.email, "Email", "ada@engines.example", home)
        vault.profiles.insert(Profile(name: "Business", choices: vault.profiles[1].choices), at: 1)
        let business = vault.profiles[1].id
        save(.street, "Street address", "Engine Yard 3", business)
        vault.choose(nil, for: vault.slots.first { $0.kind == .phone }!.id, in: business)
        return vault
    }

    // MARK: A real browser

    private static func e2e(pid: pid_t, folder: URL) async {
        var log: [String] = ["trusted: \(AXIsProcessTrusted())"]
        defer { try? log.joined(separator: "\n").write(to: folder.appending(path: "e2e.txt"), atomically: true, encoding: .utf8) }
        let model = PanelModel(app: AppModel(sample: sample))
        func dump(_ title: String) {
            log.append("\n== \(title): \(model.phase), host \(model.host)")
            log.append("profiles: " + model.app.vault.profiles.map { "\($0.name) \(model.coverage[$0.id]?.percent ?? -1)%\($0.id == model.profile ? " (chosen)" : "")" }.joined(separator: ", "))
            log.append("skipped: \(model.skipped)")
            for row in model.rows {
                let f = row.field
                log.append("\(f.id) \(f.control) label=\(f.label.debugDescription) ph=\(f.placeholder.debugDescription) id=\(f.domID.debugDescription) near=\(f.nearby.debugDescription) value=\(f.value.debugDescription) entered=\(row.shown.debugDescription) options=\(f.options.map(\.title)) frame=\(f.frame) -> \(row.identity.name) [\(row.identity.kind?.rawValue ?? "-")] \(summary(row.offer)) on=\(row.isOn) \(row.state) \(row.foreignHost ?? "")")
            }
        }
        let start = Date()
        _ = await model.load(pid: pid)
        log.append("read in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        dump("before")
        let fillStart = Date()
        model.fill()
        while model.isWorking { try? await Task.sleep(for: .milliseconds(20)) }
        log.append("filled in \(Int(Date().timeIntervalSince(fillStart) * 1000)) ms")
        dump("after fill")
        model.reset()
        _ = await model.load(pid: pid)
        dump("read again")
        model.save()
        log.append("\nvault: " + model.app.vault.slots.map { "\($0.name)=\($0.values.map(\.text))" }.joined(separator: "; "))
    }

    private static func watch(pid: pid_t, folder: URL) async {
        func note(_ text: String) { try? text.write(to: folder.appending(path: "watch.txt"), atomically: true, encoding: .utf8) }
        let model = PanelModel(app: AppModel(sample: sample))
        await model.load(pid: pid)
        guard let page = model.page else { note("no page: \(model.phase)"); return }
        let watcher = FormWatcher(reader: model.reader)
        keep.append(watcher)
        var result: String?
        watcher.start(page) { sent in
            let asks = model.ask(sent, profile: model.profile)
            result = "SENT asks=\(asks) " + model.rows.map { "\($0.name)=\($0.shown)" }.joined(separator: "; ")
        }
        note("watching")
        for _ in 0..<48 where result == nil { try? await Task.sleep(for: .seconds(0.25)) }
        note(result ?? "QUIET")
    }

    private static var emptyForm: [FormField] {
        var fields = ["First name", "Last name", "Work email", "Phone number", "Company", "Short bio", "Password", "Card number"]
            .enumerated().map { FormField(id: $0, label: $1) }
        fields[6].isSecure = true
        return fields
    }

    private static func clicks(_ folder: URL) async {
        let panel = PanelController(app: AppModel(sample: sample), openSlots: { _ in }, openAccess: {})
        keep.append(panel)
        let model = panel.model
        var log: [String] = []
        func press(_ x: CGFloat, _ y: CGFloat, for seconds: Double = 0.05) async {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeKey }) else { log.append("no window"); return }
            let point = CGPoint(x: x, y: window.frame.height - y)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                if let event { window.sendEvent(event) }
                try? await Task.sleep(for: .seconds(type == .leftMouseDown ? seconds : 0.35))
            }
        }
        func state(_ what: String) {
            let row = model.rows.first { $0.id == 2 }
            log.append("\(what): profile \(model.profileName), email \(row?.shown ?? "-") on=\(row?.isOn ?? false) open=\(model.expanded.map(String.init) ?? "-") tried=\(model.rows.count { $0.state != .idle }) shown=\(panel.isShown)")
        }
        let space = NSScreen.screens[0].visibleFrame
        model.show(Page(pid: 0, host: "conference.example", fields: emptyForm, foreignHosts: [:]))
        panel.present(at: CGPoint(x: space.minX + 60, y: space.maxY - 40))
        try? await Task.sleep(for: .seconds(0.8))
        state("start")
        await press(133, 104); state("click Personal")
        await press(160, 336); state("click email text")
        await press(160, 365); state("click first option")
        await press(390, 336); state("click email circle")
        await press(319, 104, for: 1); state("hold Business 1 s")
        await press(319, 104, for: 2.3); state("hold Business 2.3 s")
        for (name, point) in [("top left", CGPoint(x: space.minX + 5, y: space.maxY - 5)), ("bottom right", CGPoint(x: space.maxX - 5, y: space.minY + 5)), ("middle", CGPoint(x: space.midX, y: space.midY))] {
            panel.present(at: point)
            try? await Task.sleep(for: .seconds(0.4))
            let frame = NSApp.windows.first { $0.isVisible && $0.canBecomeKey }?.frame.insetBy(dx: 30, dy: 30) ?? .zero
            log.append("cursor \(name) \(point): panel \(frame), on screen \(space.contains(frame)), covers cursor \(frame.contains(point))")
        }
        try? log.joined(separator: "\n").write(to: folder.appending(path: "clicks.txt"), atomically: true, encoding: .utf8)
    }

    private static func live(_ folder: URL) async {
        let panel = PanelController(app: AppModel(sample: sample), openSlots: { _ in }, openAccess: {})
        keep.append(panel)
        try? await Task.sleep(for: .seconds(0.3))
        var log = ["front: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "-")"]
        panel.toggle()
        for _ in 0..<80 where panel.model.phase == .reading { try? await Task.sleep(for: .seconds(0.1)) }
        log.append("phase \(panel.model.phase), \(panel.model.fillCount) to fill")
        try? await Task.sleep(for: .seconds(1))
        let start = Date()
        panel.model.primary()
        while panel.model.isWorking { try? await Task.sleep(for: .milliseconds(20)) }
        log.append("filled in \(Int(Date().timeIntervalSince(start) * 1000)) ms, panel shown: \(panel.isShown)")
        log += panel.model.fills.map { "\($0.identity.name): \($0.state)" }
        for _ in 0..<60 where panel.model.phase != .asking { try? await Task.sleep(for: .seconds(0.25)) }
        let spot = NSApp.windows.first { $0.isVisible && $0.canBecomeKey }
        log.append("later: \(panel.model.phase) " + panel.model.rows.map { "\($0.name)=\($0.shown)" }.joined(separator: "; ") + " at \(spot?.frame ?? .zero), has keyboard \(spot?.isKeyWindow ?? false)")
        try? await Task.sleep(for: .seconds(1))
        try? log.joined(separator: "\n").write(to: folder.appending(path: "live.txt"), atomically: true, encoding: .utf8)
    }

    private static func summary(_ offer: Offer) -> String {
        switch offer {
        case .fill(_, let value): "FILL \(value.text)"
        case .save(let slot, let old): "SAVE into \(slot?.name ?? "new")\(old.map { " replacing \($0.text)" } ?? "")"
        case .known: "KNOWN"
        case .missing: "NOTHING"
        case .refused(let refusal): "REFUSED \(refusal.name)"
        }
    }

    // MARK: Pictures

    private static func snapshots(_ folder: URL) async {
        Surface.isFlat = true
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func field(_ id: Int, _ label: String, _ value: String = "", secure: Bool = false) -> FormField {
            FormField(id: id, label: label, value: value, isSecure: secure)
        }
        let empty = emptyForm
        let typed = [field(0, "First name", "Ada"), field(1, "Last name", "Lovelace"), field(2, "Work email", "ada@newjob.example"),
                     field(3, "VAT number", "DK 12 34 56 78"), field(4, "Project name", "Difference Engine"), field(5, "", "Gate 4, ring twice")]
        for dark in [false, true] {
            let look = dark ? "dark" : "light"
            func panel(_ name: String, _ fields: [FormField], _ change: (PanelModel) async -> Void = { _ in }) async {
                let model = PanelModel(app: AppModel(sample: sample))
                if !fields.isEmpty {
                    model.show(Page(pid: 0, host: "conference.example", fields: fields, foreignHosts: [:]))
                }
                await change(model)
                await draw(PanelView(model: model, stage: Stage(), openSlots: { _ in }, openAccess: {}).padding(30), to: folder.appending(path: "\(name)-\(look).png"), dark: dark)
            }
            await panel("1-fill", empty)
            await panel("2-save", typed)
            await panel("3-mixed", empty.dropLast(4) + [field(8, "VAT number", "DK 12 34 56 78")]) { $0.expand(2); $0.cursor = 2 }
            await panel("4-done", empty) { model in
                for at in model.rows.indices where model.rows[at].isFill { model.rows[at].state = at == 3 ? .failed : .done }
            }
            await panel("5-access", []) { $0.fail(.needsAccess) }
            await panel("6-noform", []) { $0.fail(.problem(.noFields(host: "example.com"))) }
            let asked = PanelModel(app: AppModel(sample: sample))
            _ = asked.ask(Page(pid: 0, host: "conference.example", fields: typed, foreignHosts: [:]), profile: asked.app.vault.profiles[0].id)
            await draw(PanelView(model: asked, stage: Stage(), openSlots: { _ in }, openAccess: {}).padding(30), to: folder.appending(path: "a-ask-\(look).png"), dark: dark)
            let app = AppModel(sample: sample)
            let shelf = Shelf()
            shelf.selection = .profile(app.vault.profiles[1].id)
            await draw(SlotsView(app: app, shelf: shelf).frame(width: 780, height: 540), to: folder.appending(path: "7-slots-\(look).png"), dark: dark)
            await draw(SettingsView(app: app, openWelcome: {}), to: folder.appending(path: "8-settings-\(look).png"), dark: dark)
            await draw(WelcomeView(app: app, openDemo: {}, isTrusted: false), to: folder.appending(path: "9-welcome-\(look).png"), dark: dark)
        }
    }

    private static func draw(_ view: some View, to file: URL, dark: Bool) async {
        let backdrop = dark ? Color(white: 0.16) : Color(white: 0.93)
        let host = NSHostingView(rootView: view.background(backdrop))
        let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: 100, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        for _ in 0..<3 {
            try? await Task.sleep(for: .milliseconds(120))
            window.setContentSize(host.fittingSize)
        }
        try? await Task.sleep(for: .milliseconds(400))
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(to: file)
        window.orderOut(nil)
        keep.append(window)
    }
}
#endif
