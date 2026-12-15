import RefillCore
import SwiftUI

/// What the window shows, kept outside it so the popover can open a profile.
@MainActor @Observable
final class Shelf {
    enum Item: Hashable { case profile(UUID), slot(UUID) }
    var selection: Item?
}

struct SlotsView: View {
    var app: AppModel
    @Bindable var shelf: Shelf
    @State private var search = ""
    @State private var doomedSlot: Slot?
    @State private var doomedProfile: Profile?

    private var slots: [Slot] {
        app.vault.slots
            .filter { slot in search.isEmpty || slot.name.localizedCaseInsensitiveContains(search) || slot.values.contains { $0.text.localizedCaseInsensitiveContains(search) } }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $shelf.selection) {
                Section("Profiles") {
                    ForEach(app.vault.profiles) { profile in
                        Label(profile.name, systemImage: "person.crop.square").badge(profile.choices.count).tag(Shelf.Item.profile(profile.id))
                    }
                    .onMove { from, to in app.change { $0.profiles.move(fromOffsets: from, toOffset: to) } }
                }
                Section("Slots") {
                    ForEach(slots) { slot in
                        Label {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(slot.name)
                                Text(summary(slot)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        } icon: { Image(systemName: slot.symbol).foregroundStyle(Color.refill) }
                        .padding(.vertical, 2).tag(Shelf.Item.slot(slot.id))
                    }
                }
            }
            .searchable(text: $search, placement: .sidebar, prompt: "Search slots")
            .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 320)
            .safeAreaInset(edge: .bottom) { addMenu }
        } detail: { detail }
        .frame(minWidth: 680, minHeight: 440)
        .confirmationDialog("Delete \(doomedSlot?.name ?? "")?", isPresented: Binding(get: { doomedSlot != nil }, set: { if !$0 { doomedSlot = nil } }), presenting: doomedSlot) { slot in
            Button("Delete slot", role: .destructive) { app.change { $0.slots.removeAll { $0.id == slot.id }; $0.tidy() } }
        } message: { slot in
            Text(slot.values.count == 1 ? "Its saved value goes with it, in every profile." : "Its \(slot.values.count) saved values go with it, in every profile.")
        }
        .confirmationDialog("Delete \(doomedProfile?.name ?? "")?", isPresented: Binding(get: { doomedProfile != nil }, set: { if !$0 { doomedProfile = nil } }), presenting: doomedProfile) { profile in
            Button("Delete profile", role: .destructive) { app.change { $0.profiles.removeAll { $0.id == profile.id }; $0.tidy() } }
        } message: { _ in Text("The saved values stay in your slots.") }
    }

    @ViewBuilder private var detail: some View {
        if let problem = app.problem {
            ContentUnavailableView("Your slots didn't open", systemImage: "exclamationmark.triangle", description: Text(problem))
        } else {
            switch shelf.selection {
            case .profile(let id):
                if let profile = app.vault.profiles.first(where: { $0.id == id }) {
                    ProfileEditor(app: app, profile: profile, copy: { copy(profile) }, delete: { doomedProfile = profile }).id(id)
                } else { hint }
            case .slot(let id):
                if let slot = app.vault.slots.first(where: { $0.id == id }) {
                    SlotEditor(app: app, slot: slot, delete: { doomedSlot = slot }).id(id)
                } else { hint }
            case nil: hint
            }
        }
    }

    @ViewBuilder private var hint: some View {
        if app.vault.slots.isEmpty {
            ContentUnavailableView("Nothing saved yet", systemImage: "tray",
                                   description: Text("Fill in a form in your browser, then press \(app.shortcut.text) to keep what you typed."))
        } else {
            ContentUnavailableView("Pick a profile or a slot", systemImage: "tray.full",
                                   description: Text("A slot holds the values you have saved. A profile picks one value from each."))
        }
    }

    private func summary(_ slot: Slot) -> String {
        let values = slot.ranked(for: "")
        guard let first = values.first else { return "Empty" }
        return (Dates.spoken(first.text) ?? first.text) + (values.count > 1 ? " and \(values.count - 1) more" : "")
    }

    private func copy(_ profile: Profile?) {
        let new = Profile(name: profile.map { "\($0.name) copy" } ?? "New profile", choices: profile?.choices ?? [:])
        app.change { $0.profiles.append(new) }
        shelf.selection = .profile(new.id)
    }

    private var addMenu: some View {
        Menu {
            Button("Profile", systemImage: "person.crop.square") { copy(nil) }
            Divider()
            let used = Set(app.vault.slots.compactMap(\.kind))
            ForEach(Kind.allCases.filter { !used.contains($0) }, id: \.self) { kind in
                Button(kind.name, systemImage: kind.symbol) { add(Slot(kind: kind, name: kind.name)) }
            }
            Divider()
            Button("Other slot") { add(Slot(name: "New slot")) }
        } label: { Label("Add", systemImage: "plus") }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .disabled(app.problem != nil)
    }

    private func add(_ slot: Slot) {
        var slot = slot
        slot.values = [SavedValue(text: "")]
        app.change { $0.slots.append(slot) }
        shelf.selection = .slot(slot.id)
    }
}

/// A profile picks one value from each slot.
private struct ProfileEditor: View {
    var app: AppModel
    @State var profile: Profile
    var copy: () -> Void
    var delete: () -> Void
    @State private var typing: UUID?
    @State private var typed = ""
    @FocusState private var isTyping: Bool

    private var slots: [Slot] { app.vault.slots.sorted { $0.name.localizedCompare($1.name) == .orderedAscending } }

    var body: some View {
        Form {
            Section { TextField("Name", text: $profile.name) }
            Section {
                ForEach(slots) { slot in
                    if typing == slot.id {
                        TextField(slot.name, text: $typed, prompt: Text("New value")).focused($isTyping)
                            .onSubmit { add(to: slot) }
                            .onExitCommand { typing = nil }
                    } else {
                        LabeledContent(slot.name) { menu(slot) }
                    }
                }
            } header: { Text("Answers") } footer: {
                Text(slots.isEmpty ? "Save a form first, and its answers appear here."
                     : "Profiles share values. Change a value in its slot, and every profile that uses it follows.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("Make a copy", action: copy)
                Button("Delete profile…", role: .destructive, action: delete).disabled(app.vault.profiles.count == 1)
            }
        }
        .formStyle(.grouped)
        .onChange(of: profile) { _, new in
            app.change { vault in if let at = vault.profiles.firstIndex(where: { $0.id == new.id }) { vault.profiles[at] = new } }
        }
    }

    private func menu(_ slot: Slot) -> some View {
        let chosen = slot.values.first { $0.id == profile.choices[slot.id] }
        return Menu {
            ForEach(slot.values.filter { !$0.text.isEmpty }) { value in
                Toggle(Dates.spoken(value.text) ?? value.text, isOn: Binding(get: { value.id == chosen?.id }, set: { _ in profile.choices[slot.id] = value.id }))
            }
            Divider()
            Button("New value…") { typed = ""; typing = slot.id; isTyping = true }
            if chosen != nil { Button("Leave out of \(profile.name)") { profile.choices[slot.id] = nil } }
        } label: {
            Text(chosen.map { Dates.spoken($0.text) ?? $0.text } ?? "Not included").foregroundStyle(chosen == nil ? .secondary : .primary).lineLimit(1)
        }
        .fixedSize()
    }

    private func add(to slot: Slot) {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        typing = nil
        guard !text.isEmpty else { return }
        let value = slot.value(saying: text) ?? SavedValue(text: text)
        app.change { vault in
            guard let at = vault.slots.firstIndex(where: { $0.id == slot.id }), !vault.slots[at].values.contains(where: { $0.id == value.id }) else { return }
            vault.slots[at].values.append(value)
        }
        profile.choices[slot.id] = value.id
    }
}

private struct SlotEditor: View {
    var app: AppModel
    @State var slot: Slot
    var delete: () -> Void

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $slot.name)
            } footer: {
                if slot.kind == .birthday { Text("Write it as year-month-day, such as 1990-03-04. Refill rewrites it the way each form wants.").font(.caption).foregroundStyle(.secondary) }
                if slot.kind == nil { Text("Refill uses this slot for fields with the same name.").font(.caption).foregroundStyle(.secondary) }
            }
            Section("Values") {
                ForEach($slot.values) { $value in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 3) {
                            TextField("Value", text: $value.text, axis: .vertical).labelsHidden().lineLimit(1...6)
                            let profiles = app.vault.users(of: value.id, in: slot.id)
                            if !profiles.isEmpty { Text("In \(profiles.formatted(.list(type: .and)))").font(.caption).foregroundStyle(.secondary) }
                            if !value.hosts.isEmpty {
                                Text("Used on \(value.hosts.prefix(4).joined(separator: ", "))\(value.hosts.count > 4 ? " and \(value.hosts.count - 4) more" : "")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if slot.values.count > 1 {
                            Button { slot.values.removeAll { $0.id == value.id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove this value").accessibilityLabel("Remove this value")
                        }
                    }
                }
                Button("Add value", systemImage: "plus") { slot.values.append(SavedValue(text: "")) }.buttonStyle(.plain).foregroundStyle(Color.refill)
            }
            Section { Button("Delete slot…", role: .destructive, action: delete) }
        }
        .formStyle(.grouped)
        .onChange(of: slot) { _, new in
            app.change { vault in if let at = vault.slots.firstIndex(where: { $0.id == new.id }) { vault.slots[at] = new } }
        }
    }
}
