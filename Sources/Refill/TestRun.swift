#if REFILL_TESTING
import AppKit
import RefillCore
import SwiftUI

/// Scripted checks for development. They use a made-up vault in memory, never the real one.
///   --e2e <browser pid> <folder>   read, fill and save the open form, and write down what happened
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
        let values: [(Kind, String, String)] = [
            (.firstName, "Ada", ""), (.lastName, "Lovelace", ""), (.email, "ada@example.org", ""),
            (.email, "ada.private@example.net", "shop.example"), (.phone, "+45 12 34 56 78", ""),
            (.company, "Analytical Engines", ""), (.street, "Sample Street 12", ""), (.postalCode, "2100", ""),
            (.city, "Copenhagen", ""), (.country, "Denmark", ""), (.nationality, "Denmark", ""), (.gender, "Male", ""), (.birthday, "1990-03-04", ""),
        ]
        for (at, (kind, text, host)) in values.enumerated() {
            vault.save(text, for: Identity(kind: kind, name: kind.name, key: kind.rawValue), host: host, now: Date(timeIntervalSinceNow: -Double(at)))
        }
        for (name, text) in [("Ankomstdato", "2027-03-04"), ("Sæde", "Vindue"), ("Billettype", "Fleks"), ("Antal kufferter", "2"), ("Bemærkning", "Ring på døren")] {
            vault.save(text, for: Identity(kind: nil, name: name, key: name), host: "")
        }
        return vault
    }

    // MARK: A real browser

    private static func e2e(pid: pid_t, folder: URL) async {
        var log: [String] = ["trusted: \(AXIsProcessTrusted())"]
        defer { try? log.joined(separator: "\n").write(to: folder.appending(path: "e2e.txt"), atomically: true, encoding: .utf8) }
        let model = PanelModel(app: AppModel(sample: sample))
        func dump(_ title: String) {
            log.append("\n== \(title): \(model.phase), host \(model.host)")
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

    private static func live(_ folder: URL) async {
        let panel = PanelController(app: AppModel(sample: sample), openSlots: {}, openAccess: {})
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
        try? await Task.sleep(for: .seconds(1))
        try? log.joined(separator: "\n").write(to: folder.appending(path: "live.txt"), atomically: true, encoding: .utf8)
    }

    private static func summary(_ offer: Offer) -> String {
        switch offer {
        case .fill(_, let value): "FILL \(value.text)"
        case .save(let slot): "SAVE into \(slot?.name ?? "new")"
        case .known: "KNOWN"
        case .nothing: "NOTHING"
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
        let empty = [field(0, "First name"), field(1, "Last name"), field(2, "Work email"), field(3, "Phone number"), field(4, "Company"),
                     field(5, "Short bio"), field(6, "Password", secure: true), field(7, "Card number")]
        let typed = [field(0, "First name", "Ada"), field(1, "Last name", "Lovelace"), field(2, "Work email", "ada@newjob.example"),
                     field(3, "VAT number", "DK 12 34 56 78"), field(4, "Project name", "Difference Engine"), field(5, "", "Gate 4, ring twice")]
        for dark in [false, true] {
            let look = dark ? "dark" : "light"
            func panel(_ name: String, _ fields: [FormField], _ change: (PanelModel) async -> Void = { _ in }) async {
                let model = PanelModel(app: AppModel(sample: sample))
                if !fields.isEmpty {
                    model.show(Page(pid: 0, host: "conference.example", fields: fields, foreignHosts: [:], window: .zero))
                }
                await change(model)
                await draw(PanelView(model: model, openSlots: {}, openAccess: {}).padding(30), to: folder.appending(path: "\(name)-\(look).png"), dark: dark)
            }
            await panel("1-fill", empty)
            await panel("2-save", typed)
            await panel("3-mixed", empty.dropLast(4) + [field(8, "VAT number", "DK 12 34 56 78")]) { $0.cursor = 1 }
            await panel("4-done", empty) { model in
                for at in model.rows.indices where model.rows[at].isFill { model.rows[at].state = at == 3 ? .failed : .done }
            }
            await panel("5-access", []) { $0.fail(.needsAccess) }
            await panel("6-noform", []) { $0.fail(.problem(.noFields(host: "example.com"))) }
            let app = AppModel(sample: sample)
            await draw(SlotsView(app: app).frame(width: 720, height: 480), to: folder.appending(path: "7-slots-\(look).png"), dark: dark)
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
