import RefillCore
import SwiftUI

struct PanelView: View {
    static let width: CGFloat = 384
    @Bindable var model: PanelModel
    var openSlots: () -> Void
    var openAccess: () -> Void
    @State private var listHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            switch model.phase {
            case .reading: reading
            case .ready: ready
            case .needsAccess:
                message("hand.raised", "Refill can't see the page yet", "Allow Refill under Accessibility. It reads a page only when you press the shortcut.",
                        button: "Allow access", action: openAccess)
            case .problem(let problem): explain(problem)
            case .broken(let text): message("exclamationmark.triangle", "Your slots didn't open", text, button: "Open slots", action: openSlots)
            }
        }
        .frame(width: Self.width)
        .modifier(Surface())
        .onHover { model.hover($0) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(model.host.isEmpty ? "Refill" : model.host)
                .font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(Color.primary)
            Spacer()
            Button(action: openSlots) { Image(systemName: "tray.full").frame(width: 28, height: 28).contentShape(Rectangle()) }
                .help("All slots").accessibilityLabel("All slots")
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

    @ViewBuilder private var ready: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                section("Ready to fill", model.fills)
                section("Not saved yet", model.saves)
                notes
            }
            .padding(.horizontal, 10).padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(max(listHeight, 1), 430))
        if !model.fills.isEmpty || !model.saves.isEmpty { footer }
    }

    @ViewBuilder private func section(_ title: String, _ rows: [PanelModel.Row]) -> some View {
        if !rows.isEmpty {
            Text(title)
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 3)
            ForEach(rows) { RowView(model: model, row: $0) }
        }
    }

    @ViewBuilder private var notes: some View {
        let lines = [
            model.known > 0 ? (model.known == 1 ? "1 field is already saved." : "\(model.known) fields are already saved.") : nil,
            model.skipped.isEmpty ? nil : "Left for you: \(model.skipped.formatted(.list(type: .and))).",
            model.refused.isEmpty ? nil : "Never read or saved: \(model.refused.formatted(.list(type: .and))). Use a password manager for those."
        ].compactMap { $0 }
        VStack(alignment: .leading, spacing: 5) {
            let blank = model.rows.filter { $0.offer == .nothing }
            if !blank.isEmpty {
                Text("Nothing saved for").font(.system(size: 12, weight: .medium)).padding(.bottom, 1)
                ForEach(blank) { BlankRow(model: model, row: $0) }
            }
            ForEach(lines, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
        }
        .font(.system(size: 12)).foregroundStyle(.secondary)
        .padding(.horizontal, 10).padding(.top, 10)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if model.canUndo {
                Button("Undo", action: model.undo).buttonStyle(FilledButton(isMain: false))
            }
            Spacer(minLength: 0)
            if model.fillCount > 0 {
                if model.saveCount > 0 {
                    Button(action: model.save) { label("Save \(model.saveCount)", "⌘S") }.buttonStyle(FilledButton(isMain: false))
                }
                Button(action: model.fill) { label(isRetry ? "Try \(model.fillCount) again" : "Fill \(count(model.fillCount))", "↩") }.buttonStyle(FilledButton())
            } else if model.saveCount > 0 {
                Button(action: model.save) { label("Save \(count(model.saveCount))", "↩") }.buttonStyle(FilledButton())
            } else {
                Label(result, systemImage: "checkmark").font(.system(size: 13, weight: .medium)).frame(height: 34)
                    .foregroundStyle(result.isEmpty ? Color.clear : .refill)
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

/// One field: what it is called, the value, and whether it takes part.
private struct RowView: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var model: PanelModel
    var row: PanelModel.Row

    private var isDone: Bool { row.state == .done }

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: row.identity.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(row.isOn ? Color.refill : .secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                caption
                Text(row.shown.replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 4)
            menu
            Image(systemName: row.state == .failed ? "exclamationmark.circle" : isDone ? "checkmark" : row.isOn ? "checkmark.circle.fill" : "circle")
                .font(.system(size: isDone ? 13 : 17, weight: isDone ? .bold : .regular))
                .foregroundStyle(row.state == .failed ? Color.orange : row.isOn ? .refill : .secondary.opacity(0.6))
                .frame(width: 22)
                .contentTransition(.symbolEffect(.replace))
        }
        .opacity(row.isOn ? 1 : 0.6)
        .padding(.horizontal, 10)
        .frame(minHeight: 48)
        .background {
            ZStack(alignment: .leading) {
                Color.primary.opacity(model.cursor == row.id ? 0.07 : 0)
                GeometryReader { space in
                    Color.refill.opacity(0.16)
                        .frame(width: still ? space.size.width : isDone ? space.size.width : 0)
                        .opacity(isDone ? 1 : 0)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .contentShape(Rectangle())
        .onTapGesture { model.toggle(row.id) }
        .onHover { if $0 { model.focus(row.id) } }
        .animation(still ? .easeOut(duration: 0.15) : .spring(response: 0.38, dampingFraction: 1), value: isDone)
        .animation(.easeOut(duration: 0.12), value: row.isOn)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(row.isOn ? [.isButton, .isSelected] : .isButton)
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
        if row.state == .failed { return "\(row.identity.name): not accepted, so copy it" }
        if let host = row.foreignHost { return "\(row.identity.name), in a frame from \(host)" }
        if row.isSave {
            if let target = row.target, let slot = model.app.vault.slots.first(where: { $0.id == target }) { return "\(row.identity.name), into \(slot.name)" }
            if case .save(let slot?) = row.offer { return "\(row.identity.name), another value for \(slot.name)" }
        }
        return row.identity.name
    }

    private var menu: some View {
        Menu {
            if case .fill(let slot, let chosen) = row.offer {
                ForEach(slot.ranked(for: model.host)) { value in
                    Toggle(Dates.spoken(value.text) ?? value.text, isOn: Binding(get: { value.id == chosen.id }, set: { _ in model.pick(value, of: slot, for: row.id) }))
                }
                Divider()
                SlotMenu(title: "Use another slot", slots: model.app.vault.slots.filter { $0.id != slot.id }) { model.connect(row.id, to: $0) }
            } else {
                if case .save(let slot?) = row.offer {
                    Section("Fill with saved instead") {
                        ForEach(slot.ranked(for: model.host)) { value in Button(Dates.spoken(value.text) ?? value.text) { model.pick(value, of: slot, for: row.id) } }
                    }
                }
                SlotMenu(title: "Save into", slots: model.app.vault.slots) { model.send(row.id, to: $0.id) }
            }
            Divider()
            Button("Copy value") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(row.text, forType: .string)
            }
        } label: {
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).frame(width: 24, height: 30).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(.secondary)
        .opacity(hasChoice || model.cursor == row.id || row.state == .failed ? 1 : 0)
        .accessibilityLabel("Other values for \(row.identity.name)")
    }

    private var hasChoice: Bool { if case .fill(let slot, _) = row.offer { slot.values.count > 1 } else { false } }
}

/// A field with no saved value can still be pointed at a slot under another name.
private struct BlankRow: View {
    var model: PanelModel
    var row: PanelModel.Row

    var body: some View {
        HStack {
            Text(row.identity.kind?.name ?? row.identity.name).foregroundStyle(.primary).lineLimit(1)
            Spacer()
            if !model.app.vault.slots.isEmpty {
                SlotMenu(title: "Use a slot", slots: model.app.vault.slots) { model.connect(row.id, to: $0) }
                    .menuStyle(.button).buttonStyle(.plain).fixedSize().foregroundStyle(Color.refill)
            }
        }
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
