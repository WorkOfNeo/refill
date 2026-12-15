import AppKit
import Observation
import RefillCore
import ServiceManagement

/// The saved slots and the settings.
@MainActor @Observable
final class AppModel {
    private(set) var vault = Vault()
    /// Set when the vault could not be opened. Nothing is written then, so the file stays as it was.
    private(set) var problem: String?
    private(set) var shortcutWorks = true
    var shortcut: Shortcut {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(shortcut), forKey: "shortcut")
            registerShortcut()
        }
    }

    /// Whether to offer to save new answers when a form Refill was opened on is sent.
    var asksAfterSending: Bool {
        didSet { UserDefaults.standard.set(asksAfterSending, forKey: "asksAfterSending") }
    }

    @ObservationIgnored var onShortcut: () -> Void = {}
    @ObservationIgnored private let hotKey = HotKey()
    @ObservationIgnored private var store: VaultStore?

    init(store: VaultStore? = nil) {
        shortcut = UserDefaults.standard.data(forKey: "shortcut")
            .flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) } ?? .standard
        asksAfterSending = UserDefaults.standard.object(forKey: "asksAfterSending") as? Bool ?? true
        do {
            let store = try store ?? VaultStore.standard()
            vault = try store.load()
            self.store = store
        } catch {
            problem = error.localizedDescription
        }
    }

    #if REFILL_TESTING
    /// Nothing saved to disk, nothing read from the keychain.
    init(sample: Vault) {
        shortcut = .standard
        asksAfterSending = true
        vault = sample
    }
    var isSample: Bool { store == nil }
    #endif

    func change(_ edit: (inout Vault) -> Void) {
        #if REFILL_TESTING
        if isSample { edit(&vault); return }
        #endif
        guard let store else { return }
        var next = vault
        edit(&next)
        guard next != vault else { return }
        do {
            try store.write(next)
            vault = next
            problem = nil
        } catch {
            problem = "Not saved: \(error.localizedDescription)"
        }
    }

    func registerShortcut() { shortcutWorks = hotKey.register(shortcut) { [weak self] in self?.onShortcut() } }
    func pauseShortcut() { hotKey.unregister() }

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set { try? newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
    }
}
