import AppKit
import Carbon

struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var letter: String

    static let standard = Shortcut(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(controlKey | optionKey), letter: "L")

    var caps: [String] {
        [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { modifiers & UInt32($0.0) != 0 }.map(\.1) + [letter]
    }

    var text: String { caps.joined() }

    init(keyCode: UInt32, modifiers: UInt32, letter: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.letter = letter
    }

    /// Nil unless the keys include ⌃, ⌥ or ⌘, so a plain letter can't be taken over everywhere.
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags
        guard !flags.isDisjoint(with: [.control, .option, .command]),
              let letter = event.charactersIgnoringModifiers?.uppercased(), letter.contains(where: { $0.isLetter || $0.isNumber || $0.isPunctuation })
        else { return nil }
        var mods = 0
        if flags.contains(.control) { mods |= controlKey }
        if flags.contains(.option) { mods |= optionKey }
        if flags.contains(.shift) { mods |= shiftKey }
        if flags.contains(.command) { mods |= cmdKey }
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(mods), letter: letter)
    }
}

/// One system-wide shortcut. Uses Carbon because it needs no Input Monitoring permission.
@MainActor
final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private static var pressed: (() -> Void)?

    /// False when the system turns the shortcut down.
    func register(_ shortcut: Shortcut, pressed: @escaping () -> Void) -> Bool {
        unregister()
        Self.pressed = pressed
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { HotKey.pressed?() } }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        let id = EventHotKeyID(signature: 0x5246_4C4C, id: 1)   // "RFLL"
        return RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}
