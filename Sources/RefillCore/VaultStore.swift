import CryptoKit
import Foundation
import Security

/// Keeps the vault in one AES-GCM encrypted file. The key lives in the login keychain.
public final class VaultStore {
    public enum Failure: LocalizedError {
        case keychain(OSStatus)
        case unreadable

        public var errorDescription: String? {
            switch self {
            case .keychain(let status):
                let reason = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
                return "The keychain did not hand over Refill's key: \(reason)"
            case .unreadable:
                return "The saved slots can't be opened with the key in your keychain."
            }
        }
    }

    private let file: URL
    private let key: SymmetricKey

    public init(file: URL, key: SymmetricKey) {
        self.file = file
        self.key = key
    }

    public static func standard() throws -> VaultStore {
        let folder = URL.applicationSupportDirectory.appending(path: "Refill")
        let file = folder.appending(path: "slots.vault")
        return VaultStore(file: file, key: try keychainKey(mayCreate: !FileManager.default.fileExists(atPath: file.path)))
    }

    public func load() throws -> Vault {
        guard FileManager.default.fileExists(atPath: file.path) else { return Vault() }
        let data = try Data(contentsOf: file)
        guard let box = try? AES.GCM.SealedBox(combined: data), let plain = try? AES.GCM.open(box, using: key),
              let vault = try? JSONDecoder().decode(Vault.self, from: plain) else { throw Failure.unreadable }
        return vault
    }

    public func write(_ vault: Vault) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let sealed = try AES.GCM.seal(JSONEncoder().encode(vault), using: key)
        try sealed.combined!.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// Makes a key only when there is no vault yet, so a lost key can never silently replace one that is needed.
    private static func keychainKey(mayCreate: Bool) throws -> SymmetricKey {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: "Refill", kSecAttrAccount: "vault-key",
        ]
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        if status == errSecSuccess, let data = found as? Data { return SymmetricKey(data: data) }
        guard status == errSecItemNotFound, mayCreate else { throw Failure.keychain(status) }
        let key = SymmetricKey(size: .bits256)
        let added = SecItemAdd(query.merging([
            kSecValueData: key.withUnsafeBytes { Data($0) },
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecAttrLabel: "Refill slots",
        ]) { $1 } as CFDictionary, nil)
        guard added == errSecSuccess else { throw Failure.keychain(added) }
        return key
    }
}
