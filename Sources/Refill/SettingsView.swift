import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var app: AppModel
    var openWelcome: () -> Void
    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var opensAtLogin = false
    @State private var isTrusted = AXIsProcessTrusted()

    var body: some View {
        Form {
            Section {
                LabeledContent("Shortcut") {
                    HStack {
                        if isRecording { Text("Press the new keys").foregroundStyle(.secondary) } else { KeyCaps(caps: app.shortcut.caps) }
                        Button(isRecording ? "Cancel" : "Change") { isRecording ? stop() : record() }
                        if !isRecording, app.shortcut != .standard { Button("Reset") { app.shortcut = .standard } }
                    }
                }
                Toggle("Ask to save new answers after a form is sent", isOn: $app.asksAfterSending)
                Toggle("Open at login", isOn: $opensAtLogin)
            } footer: {
                if !app.shortcutWorks { Text("Another app holds this shortcut. Pick different keys.").foregroundStyle(.orange) }
            }
            Section {
                LabeledContent("Accessibility") {
                    if isTrusted { Label("Allowed", systemImage: "checkmark").foregroundStyle(Color.refill) } else { Button("Allow access", action: openWelcome) }
                }
            } footer: {
                Text("Refill reads a page only when you press the shortcut on it. If it asks to save afterwards, it follows that one form until you leave it. Your slots are encrypted on this Mac, and Refill never goes online.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { opensAtLogin = app.opensAtLogin; isTrusted = AXIsProcessTrusted() }
        .onDisappear(perform: stop)
        .onChange(of: opensAtLogin) { _, new in
            if new != app.opensAtLogin { app.opensAtLogin = new; opensAtLogin = app.opensAtLogin }
        }
    }

    private func record() {
        isRecording = true
        app.pauseShortcut()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop() } else if let shortcut = Shortcut(event) { app.shortcut = shortcut; stop() }
            return nil
        }
    }

    private func stop() {
        guard isRecording else { return }
        isRecording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        app.registerShortcut()
    }
}
