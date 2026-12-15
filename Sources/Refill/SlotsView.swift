import RefillCore
import SwiftUI

struct SlotsView: View {
    var app: AppModel
    @State private var selection: UUID?
    @State private var search = ""
    @State private var doomed: Slot?

    private var slots: [Slot] {
        app.vault.slots
            .filter { slot in search.isEmpty || slot.name.localizedCaseInsensitiveContains(search) || slot.values.contains { $0.text.localizedCaseInsensitiveContains(search) } }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationSplitView {
            List(slots, selection: $selection) { slot in
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(slot.name)
                        Text(slot.ranked(for: "").first?.text ?? "Empty").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                } icon: { Image(systemName: slot.symbol).foregroundStyle(Color.refill) }
                .padding(.vertical, 3)
            }
            .searchable(text: $search, placement: .sidebar, prompt: "Search slots")
            .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 300)
            .safeAreaInset(edge: .bottom) { addMenu }
        } detail: {
            if let problem = app.problem {
                ContentUnavailableView("Your slots didn't open", systemImage: "exclamationmark.triangle", description: Text(problem))
            } else if let slot = app.vault.slots.first(where: { $0.id == selection }) {
                SlotEditor(app: app, slot: slot, delete: { doomed = slot }).id(slot.id)
            } else if app.vault.slots.isEmpty {
                ContentUnavailableView("No slots yet", systemImage: "tray",
                                       description: Text("Fill in a form in your browser, then press \(app.shortcut.text) to keep what you typed."))
            } else {
                ContentUnavailableView("Pick a slot", systemImage: "tray.full", description: Text("See and change the values it holds."))
            }
        }
        .frame(minWidth: 620, minHeight: 400)
        .confirmationDialog("Delete \(doomed?.name ?? "")?", isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }), presenting: doomed) { slot in
            Button("Delete slot", role: .destructive) { app.change { $0.slots.removeAll { $0.id == slot.id }; $0.tidy() } }
        } message: { slot in
            Text(slot.values.count == 1 ? "Its saved value goes with it." : "Its \(slot.values.count) saved values go with it.")
        }
    }

    private var addMenu: some View {
        Menu {
            let used = Set(app.vault.slots.compactMap(\.kind))
            ForEach(Kind.allCases.filter { !used.contains($0) }, id: \.self) { kind in
                Button(kind.name, systemImage: kind.symbol) { add(Slot(kind: kind, name: kind.name)) }
            }
            Divider()
            Button("Something else") { add(Slot(name: "New slot")) }
        } label: { Label("Add slot", systemImage: "plus") }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .disabled(app.problem != nil)
    }

    private func add(_ slot: Slot) {
        var slot = slot
        slot.values = [SavedValue(text: "")]
        app.change { $0.slots.append(slot) }
        selection = slot.id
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
