import AppKit
import SwiftUI

/// First run: one permission, then one shortcut to learn.
struct WelcomeView: View {
    var app: AppModel
    var openDemo: () -> Void
    @State var isTrusted = AXIsProcessTrusted()
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84).padding(.bottom, 14)
            if isTrusted {
                Text("Open a form and press").font(.system(size: 22, weight: .semibold)).tracking(-0.3)
                KeyCaps(caps: app.shortcut.caps, size: 22).padding(.vertical, 18)
                Text("Click a profile to see its answers, or hold it for 2 seconds to fill the form. After you type something new, press the same keys to keep it.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Try it on a demo form", action: openDemo).buttonStyle(FilledButton()).padding(.top, 22)
            } else {
                Text("Let Refill see the form").font(.system(size: 22, weight: .semibold)).tracking(-0.3).padding(.bottom, 8)
                Text("macOS calls this Accessibility. Refill uses it to read and fill the page in front of you, only when you press \(app.shortcut.text) on it. It never reads passwords, and it never goes online.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Allow access", action: Self.ask).buttonStyle(FilledButton()).padding(.top, 22)
            }
        }
        .font(.system(size: 13))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 40).padding(.top, 34).padding(.bottom, 34)
        .frame(width: 420)
        .animation(.easeOut(duration: 0.2), value: isTrusted)
        .onReceive(clock) { _ in isTrusted = AXIsProcessTrusted() }
    }

    /// Adds Refill to the Accessibility list and opens it, so there is only a switch to turn on.
    static func ask() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}
