import RefillCore
import SwiftUI

struct PanelView: View {
    static let width: CGFloat = 392
    @Bindable var model: PanelModel
    var stage: Stage
    /// Opens the window on a profile, or where it was.
    var openSlots: (UUID?) -> Void
    var openAccess: () -> Void
    @State private var listHeight: CGFloat = 0
    @State private var profilesHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            switch model.phase {
            case .reading: reading
            case .ready, .asking: form
            case .needsAccess:
                message("hand.raised", "Refill can't see the page yet", "Allow Refill under Accessibility. It reads a page only when you press the shortcut on it.",
                        button: "Allow access", action: openAccess)
            case .problem(let problem): explain(problem)
            case .broken(let text): message("exclamationmark.triangle", "Your slots didn't open", text, button: "Open slots", action: { openSlots(nil) })
            }
        }
        .frame(width: Self.width)
        .modifier(Surface())
        .onHover { model.hover($0) }
    }

    private var header: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.phase == .asking ? "Keep what you typed?" : model.host.isEmpty ? "Refill" : model.host)
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.primary).lineLimit(1).truncationMode(.middle)
                if model.phase == .asking { Text("New answers from \(model.host)").font(.system(size: 12)).lineLimit(1).truncationMode(.middle) }
            }
            Spacer()
            Button { openSlots(nil) } label: { Image(systemName: "tray.full").frame(width: 28, height: 28).contentShape(Rectangle()) }
                .help("Profiles and slots").accessibilityLabel("Profiles and slots")
            Button(action: model.close) { Image(systemName: "xmark").frame(width: 28, height: 28).contentShape(Rectangle()) }
                .help("Close (esc)").accessibilityLabel("Close")
        }
        .buttonStyle(.plain)
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.leading, 20).padding(.trailing, 12).padding(.top, 14).padding(.bottom, 6)
    }

    private var reading: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Reading the form…").foregroundStyle(.secondary)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 22)
    }

    @ViewBuilder private var form: some View {
        ProfileGrid(model: model) { openSlots($0) }
            .padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 6)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { profilesHeight = $0 }
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    section("Ready to fill", model.fills)
                    section(model.phase == .asking ? "Save to \(model.profileName)" : "Not in \(model.profileName) yet", model.saves)
                    if model.phase == .ready { notes }
                }
                .padding(.horizontal, 10).padding(.bottom, 12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(max(listHeight, 1), max(120, min(430, stage.room - profilesHeight - 112))))
            .onChange(of: model.cursor) { _, id in if let id, !model.isHovered { scroll.scrollTo(id) } }
        }
        if !model.fills.isEmpty || !model.saves.isEmpty { footer }
    }

    @ViewBuilder private func section(_ title: String, _ rows: [PanelModel.Row]) -> some View {
        if !rows.isEmpty {
            heading(title)
            ForEach(rows) { RowView(model: model, row: $0).id($0.id) }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 3)
    }

    @ViewBuilder private var notes: some View {
        let lines = [
            model.known > 0 ? (model.known == 1 ? "1 field already matches this profile." : "\(model.known) fields already match this profile.") : nil,
            model.skipped.isEmpty ? nil : "Left for you: \(model.skipped.formatted(.list(type: .and))).",
            model.refused.isEmpty ? nil : "Never read or saved: \(model.refused.formatted(.list(type: .and))). Use a password manager for those."
        ].compactMap { $0 }
        if !model.blanks.isEmpty {
            heading("Nothing in \(model.profileName) for")
            ForEach(model.blanks) { BlankRow(model: model, row: $0).id($0.id) }
        }
        VStack(alignment: .leading, spacing: 5) {
            ForEach(lines, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
        }
        .font(.system(size: 12)).foregroundStyle(.secondary)
        .padding(.horizontal, 10).padding(.top, lines.isEmpty ? 0 : 10)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if model.canUndo {
                Button("Undo", action: model.undo).buttonStyle(FilledButton(isMain: false))
            }
            Spacer(minLength: 0)
            if model.phase == .asking, model.saveCount > 0 || result.isEmpty {
                Button("Not now", action: model.close).buttonStyle(FilledButton(isMain: false))
                Button("Save \(count(model.saveCount))", action: model.save).buttonStyle(FilledButton()).disabled(model.saveCount == 0)
            } else if model.fillCount > 0 {
                if model.saveCount > 0 {
                    Button(action: model.save) { label("Save \(model.saveCount)", "⌘S") }.buttonStyle(FilledButton(isMain: false))
                }
                Button(action: model.fill) { label(isRetry ? "Try \(model.fillCount) again" : "Fill \(count(model.fillCount))", "↩") }.buttonStyle(FilledButton())
            } else if model.saveCount > 0 {
                Button(action: model.save) { label("Save \(count(model.saveCount))", "↩") }.buttonStyle(FilledButton())
            } else {
                Label(result, systemImage: "checkmark").font(.system(size: 13, weight: .medium)).frame(height: 34)
                    .foregroundStyle(Color.refill).opacity(result.isEmpty ? 0 : 1)
            }
        }
        .disabled(model.isWorking)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(alignment: .top) { Rectangle().fill(.primary.opacity(0.08)).frame(height: 1) }
    }

    private var isRetry: Bool { model.fills.contains { $0.state == .failed } && !model.fills.contains { $0.isOn && $0.state == .idle } }

    private var result: String {
        let filled = model.fills.count { $0.state == .done }, saved = model.saves.count { $0.state == .done }
        return [filled > 0 ? "Filled \(filled)" : nil, saved > 0 ? "Saved \(saved)" : nil].compactMap { $0 }.joined(separator: ", ")
    }

    private func count(_ n: Int) -> String { n == 1 ? "1 field" : "\(n) fields" }

    private func label(_ title: String, _ key: String) -> some View {
        HStack(spacing: 8) { Text(title); Text(key).opacity(0.65) }
    }

    @ViewBuilder private func explain(_ problem: ReadProblem) -> some View {
        switch problem {
        case .notABrowser(let app):
            message("macwindow", "\(app) isn't a browser", "Open the form in your browser, then press \(model.app.shortcut.text) there.")
        case .noPage:
            message("macwindow", "No page to read", "Click into the page with the form, then press \(model.app.shortcut.text) again.")
        case .noFields:
            message("rectangle.dashed", "No form on this page", "If the form is still loading, press \(model.app.shortcut.text) again in a moment.")
        }
    }

    private func message(_ symbol: String, _ title: String, _ text: String, button: String? = nil, action: @escaping () -> Void = {}) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(.secondary).frame(width: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(text).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let button { Button(button, action: action).buttonStyle(FilledButton()).padding(.top, 8) }
            }
        }
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 20)
    }
}

/// Profiles, each with how much of this form it can answer. Click to see the answers, hold to fill them.
private struct ProfileGrid: View {
    var model: PanelModel
    var new: (UUID) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
            ForEach(model.app.vault.profiles) { ProfileCell(model: model, profile: $0) }
            Menu {
                Button("Empty profile") { add(nil) }
                ForEach(model.app.vault.profiles) { profile in Button("Copy of \(profile.name)") { add(profile) } }
            } label: {
                Label("New profile", systemImage: "plus").font(.system(size: 13, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).padding(.horizontal, 12)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(.secondary)
        }
    }

    private func add(_ source: Profile?) {
        let profile = Profile(name: source.map { "\($0.name) copy" } ?? "New profile", choices: source?.choices ?? [:])
        model.app.change { $0.profiles.append(profile) }
        new(profile.id)
    }
}

private struct ProfileCell: View {
    static let hold = 2.0
    @Environment(\.accessibilityReduceMotion) private var still
    var model: PanelModel
    var profile: Profile
    @State private var isPressed = false

    private var isSelected: Bool { model.profile == profile.id }
    private var coverage: Coverage { model.coverage[profile.id] ?? Coverage(answered: 0, total: 0) }
    private var canHold: Bool { model.phase == .ready && coverage.answered > 0 && !model.isWorking }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(spacing: 8) {
            Text(profile.name).font(.system(size: 13, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.9)
            Spacer(minLength: 0)
            if model.phase == .ready {
                Text("\(coverage.percent)%").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(coverage.isFull ? Color.refill : .secondary)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background {
            ZStack(alignment: .leading) {
                coverage.isFull && model.phase == .ready ? Color.refill.opacity(0.14) : Color.primary.opacity(0.06)
                // The level rises while the button is held. Letting go early drains it.
                GeometryReader { space in
                    Color.refill.opacity(0.34).frame(width: isPressed && canHold ? space.size.width : 0)
                        .animation(isPressed ? .linear(duration: Self.hold) : .spring(response: 0.3, dampingFraction: 1), value: isPressed)
                }
            }
            .clipShape(shape)
        }
        .overlay { shape.strokeBorder(isSelected ? Color.refill : .clear, lineWidth: 2) }
        .contentShape(shape)
        .scaleEffect(isPressed && !still ? 0.98 : 1)
        .animation(.easeOut(duration: 0.12), value: isPressed)
        .onLongPressGesture(minimumDuration: Self.hold, maximumDistance: 14) {
            if canHold { model.fill() }
        } onPressingChanged: { pressing in
            if pressing { model.select(profile.id) }
            isPressed = pressing
        }
        .help(model.phase == .ready ? "Click to see the answers. Hold for 2 seconds to fill." : "Save to this profile")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.phase == .ready ? "\(profile.name), answers \(coverage.answered) of \(coverage.total) fields" : profile.name)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.select(profile.id) }
        .accessibilityAction(named: "Fill the form") { model.select(profile.id); model.fill() }
    }
}

/// One field: what it is called and the value. Clicking shows the other saved values; only the circle leaves it out.
private struct RowView: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var model: PanelModel
    var row: PanelModel.Row

    private var isDone: Bool { row.state == .done }
    private var values: [SavedValue] { row.slot?.ranked(for: model.host) ?? [] }
    /// For a typed answer even one saved value is a real alternative.
    private var hasOptions: Bool { model.phase == .ready && values.count > (row.isSave ? 0 : 1) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                content
                RowMenu(model: model, row: row).opacity(model.cursor == row.id || row.state == .failed ? 1 : 0)
                circle
            }
            .padding(.leading, 10).padding(.trailing, 4)
            .frame(minHeight: 48)
            if model.expanded == row.id { ValueList(model: model, row: row, values: values) }
        }
        .background {
            ZStack(alignment: .leading) {
                Color.primary.opacity(model.cursor == row.id || model.expanded == row.id ? 0.07 : 0)
                GeometryReader { space in
                    Color.refill.opacity(0.16).frame(width: still || isDone ? space.size.width : 0).opacity(isDone ? 1 : 0)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .onHover { if $0 { model.focus(row.id) } }
        .animation(still ? .easeOut(duration: 0.15) : .spring(response: 0.38, dampingFraction: 1), value: isDone)
        .animation(still ? nil : .spring(response: 0.28, dampingFraction: 1), value: model.expanded)
        .animation(.easeOut(duration: 0.12), value: row.isOn)
    }

    private var content: some View {
        HStack(spacing: 11) {
            Image(systemName: row.identity.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(row.isOn ? Color.refill : .secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                caption
                HStack(spacing: 5) {
                    Text(row.shown.replacingOccurrences(of: "\n", with: " ")).font(.system(size: 14, weight: .medium)).lineLimit(1)
                    if hasOptions {
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                            .rotationEffect(.degrees(model.expanded == row.id ? 180 : 0))
                    }
                }
            }
            Spacer(minLength: 4)
        }
        .opacity(row.isOn ? 1 : 0.6)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { if hasOptions, !isDone { model.expand(row.id) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(hasOptions ? .isButton : [])
        .accessibilityHint(hasOptions ? "Shows other saved values" : "")
    }

    private var circle: some View {
        Button { model.toggle(row.id) } label: {
            Image(systemName: row.state == .failed ? "exclamationmark.circle" : isDone ? "checkmark" : row.isOn ? "checkmark.circle.fill" : "circle")
                .font(.system(size: isDone ? 13 : 17, weight: isDone ? .bold : .regular))
                .foregroundStyle(row.state == .failed ? Color.orange : row.isOn ? .refill : .secondary.opacity(0.6))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 36, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDone)
        .accessibilityLabel("\(row.isSave ? "Save" : "Fill") \(row.identity.name)")
        .accessibilityAddTraits(row.isOn ? .isSelected : [])
    }

    @ViewBuilder private var caption: some View {
        if row.isSave, !row.identity.isNamed, row.target == nil {
            TextField("Name this slot to save it", text: Binding(get: { row.newName }, set: { model.rename(row.id, $0) }))
                .textFieldStyle(.plain).font(.system(size: 12))
        } else {
            Text(captionText).font(.system(size: 12)).foregroundStyle(row.state == .failed ? Color.orange : .secondary).lineLimit(1)
        }
    }

    private var captionText: String {
        let name = row.identity.name
        if row.state == .failed { return "\(name): not accepted, so copy it" }
        if let host = row.foreignHost { return "\(name), in a frame from \(host)" }
        if model.isOnce(row) { return "\(name), this time only" }
        if row.isSave {
            if let target = row.target, let slot = model.app.vault.slots.first(where: { $0.id == target }) { return "\(name), into \(slot.name)" }
            if case .save(_, let old?) = row.offer { return "\(name), replaces \(Dates.spoken(old.text) ?? old.text)" }
        }
        return name
    }
}

/// The saved values of a slot, with the profiles that use each.
private struct ValueList: View {
    var model: PanelModel
    var row: PanelModel.Row
    var values: [SavedValue]

    private var chosen: UUID? { if case .fill(_, let value) = row.offer { value.id } else { nil } }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(values) { value in
                Button { if let slot = row.slot { model.pick(value, of: slot, for: row.id) } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.refill)
                            .opacity(value.id == chosen ? 1 : 0).frame(width: 14)
                        Text(Dates.spoken(value.text) ?? value.text).font(.system(size: 13)).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(users(of: value)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).layoutPriority(-1)
                    }
                    .padding(.leading, 23).padding(.trailing, 12).frame(height: 30).contentShape(Rectangle())
                }
                .buttonStyle(HoverButton())
            }
        }
        .padding(.bottom, 8)
    }

    private func users(of value: SavedValue) -> String {
        guard let slot = row.slot else { return "" }
        return model.app.vault.users(of: value.id, in: slot.id).joined(separator: ", ")
    }
}

private struct HoverButton: ButtonStyle {
    @State private var isHovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.12 : isHovered ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.horizontal, 6)
            .onHover { isHovered = $0 }
    }
}

/// The less common things to do with a row.
private struct RowMenu: View {
    var model: PanelModel
    var row: PanelModel.Row

    var body: some View {
        Menu {
            if model.isOnce(row) { Button("Always use in \(model.profileName)") { model.keepInProfile(row) } }
            if row.isFill {
                SlotMenu(title: "Use another slot", slots: model.app.vault.slots.filter { $0.id != row.slot?.id }) { model.connect(row.id, to: $0) }
            } else {
                SlotMenu(title: "Save into", slots: model.app.vault.slots) { model.send(row.id, to: $0.id) }
            }
            Button("Copy value") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(row.text, forType: .string)
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).frame(width: 26, height: 44).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(.secondary).fixedSize()
        .accessibilityLabel("More for \(row.identity.name)")
    }
}

/// A field the profile has nothing for. It can take a value from another profile, or a slot under another name.
private struct BlankRow: View {
    var model: PanelModel
    var row: PanelModel.Row

    private var values: [SavedValue] { row.slot?.ranked(for: model.host) ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(row.name).font(.system(size: 13)).lineLimit(1)
                Spacer()
                if !values.isEmpty {
                    Text("Choose").foregroundStyle(Color.refill)
                } else if !model.app.vault.slots.isEmpty {
                    SlotMenu(title: "Use a slot", slots: model.app.vault.slots) { model.connect(row.id, to: $0) }
                        .menuStyle(.button).buttonStyle(.plain).fixedSize().foregroundStyle(Color.refill)
                }
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10).frame(height: 30).contentShape(Rectangle())
            .onTapGesture { model.expand(row.id) }
            if model.expanded == row.id { ValueList(model: model, row: row, values: values) }
        }
        .background(Color.primary.opacity(model.cursor == row.id || model.expanded == row.id ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { if $0 { model.focus(row.id) } }
    }
}

private struct SlotMenu: View {
    var title: String
    var slots: [Slot]
    var pick: (Slot) -> Void

    var body: some View {
        Menu(title) {
            ForEach(slots.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }) { slot in
                Button(slot.name) { pick(slot) }
            }
        }
        .disabled(slots.isEmpty)
    }
}
