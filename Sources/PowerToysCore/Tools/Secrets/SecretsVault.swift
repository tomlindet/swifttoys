import CryptoKit
import Darwin
import Foundation
import Security

public enum SecretMemory {
    /// Overwrites a mutable Data buffer in place using memset_s so the compiler cannot optimize it away.
    public static func wipe(_ data: inout Data) {
        guard !data.isEmpty else { return }
        let count = data.count
        data.withUnsafeMutableBytes { rawBuffer in
            if let base = rawBuffer.baseAddress {
                _ = memset_s(base, count, 0, count)
            }
        }
        data.removeAll(keepingCapacity: false)
    }
}

public enum SecretsVaultError: LocalizedError, Equatable {
    case keychainError(OSStatus)
    case corruptedVault
    case secretNotFound
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .keychainError(let status):
            let msg = (SecCopyErrorMessageString(status, nil) as String?) ?? "OSStatus \(status)"
            return "Keychain error: \(msg)"
        case .corruptedVault:
            return "The encrypted secrets vault could not be decrypted or is corrupted."
        case .secretNotFound:
            return "No password has been stored for this entry yet."
        case .encodingFailed:
            return "Failed to encode or decode secret data."
        }
    }
}

public protocol VaultKeyProvider: Sendable {
    func loadOrCreateKey() throws -> SymmetricKey
}

/// Stores a single 256-bit AES vault master key in the user's encrypted macOS Login Keychain,
/// ACL-bound to PowerToys.app's code signing identity.
public struct KeychainVaultKeyProvider: VaultKeyProvider {
    public let service: String
    public let account: String

    public init(
        service: String = "local.thomas.powertoys.secrets-vault",
        account: String = "master-key-v1"
    ) {
        self.service = service
        self.account = account
    }

    public func loadOrCreateKey() throws -> SymmetricKey {
        if let existing = try loadExistingKey() {
            return existing
        }

        let newKey = SymmetricKey(size: .bits256)
        var rawData = newKey.withUnsafeBytes { Data($0) }
        defer { SecretMemory.wipe(&rawData) }

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "PowerToys Secrets Vault Key",
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: rawData
        ]

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        if status == errSecDuplicateItem {
            if let existing = try loadExistingKey() {
                return existing
            }
        }
        guard status == errSecSuccess else {
            throw SecretsVaultError.keychainError(status)
        }
        return newKey
    }

    private func loadExistingKey() throws -> SymmetricKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw SecretsVaultError.keychainError(status)
        }
        guard var data = result as? Data, data.count == 32 else {
            throw SecretsVaultError.corruptedVault
        }
        defer { SecretMemory.wipe(&data) }
        return SymmetricKey(data: data)
    }
}

private struct EncryptedVaultFile: Codable {
    var version: Int
    var entries: [String: String] // id -> base64(AES.GCM.SealedBox.combined)

    init(version: Int = 1, entries: [String: String] = [:]) {
        self.version = version
        self.entries = entries
    }
}

/// Encrypted on-disk vault storing each secret with AES-256-GCM (fresh random 96-bit nonce per save,
/// entry ID bound as Additional Authenticated Data) and 0600 file permissions.
public final class SecretsVault {
    public let vaultURL: URL
    private let keyProvider: VaultKeyProvider

    public static var defaultVaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("powertoys", isDirectory: true)
            .appendingPathComponent("secrets.vault", isDirectory: false)
    }

    public init(
        vaultURL: URL = SecretsVault.defaultVaultURL,
        keyProvider: VaultKeyProvider = KeychainVaultKeyProvider()
    ) {
        self.vaultURL = vaultURL
        self.keyProvider = keyProvider
    }

    /// Checks whether ciphertext exists for `id` without touching Keychain or decrypting.
    public func hasSecret(for id: String) -> Bool {
        guard let vault = try? readVaultFile() else { return false }
        return vault.entries[id] != nil
    }

    /// Lists entry IDs currently stored in the vault without touching Keychain.
    public func storedIDs() -> Set<String> {
        guard let vault = try? readVaultFile() else { return [] }
        return Set(vault.entries.keys)
    }

    /// Encrypts and stores `secret` for `id`, wiping the transient plaintext byte buffer immediately.
    public func setSecret(_ secret: String, for id: String) throws {
        var plaintext = Data(secret.utf8)
        defer { SecretMemory.wipe(&plaintext) }

        let key = try keyProvider.loadOrCreateKey()
        let aad = Data(id.utf8)
        let sealed = try AES.GCM.seal(plaintext, using: key, authenticating: aad)
        guard let combined = sealed.combined else {
            throw SecretsVaultError.encodingFailed
        }

        var vault = (try? readVaultFile()) ?? EncryptedVaultFile()
        vault.entries[id] = combined.base64EncodedString()
        try writeVaultFile(vault)
    }

    /// Decrypts the secret for `id` on the fly into a mutable byte buffer, invokes `body`,
    /// and wipes the plaintext buffer immediately when `body` returns or throws.
    public func withDecryptedSecret<T>(for id: String, _ body: (inout Data) throws -> T) throws -> T {
        let vault = try readVaultFile()
        guard let encoded = vault.entries[id] else {
            throw SecretsVaultError.secretNotFound
        }
        guard let combined = Data(base64Encoded: encoded) else {
            throw SecretsVaultError.corruptedVault
        }

        let key = try keyProvider.loadOrCreateKey()
        let aad = Data(id.utf8)
        let sealedBox: AES.GCM.SealedBox
        var plaintext: Data
        do {
            sealedBox = try AES.GCM.SealedBox(combined: combined)
            plaintext = try AES.GCM.open(sealedBox, using: key, authenticating: aad)
        } catch {
            throw SecretsVaultError.corruptedVault
        }
        defer { SecretMemory.wipe(&plaintext) }
        return try body(&plaintext)
    }

    /// Removes the encrypted entry for `id` from the vault file.
    public func removeSecret(for id: String) throws {
        guard FileManager.default.fileExists(atPath: vaultURL.path) else { return }
        var vault = try readVaultFile()
        guard vault.entries.removeValue(forKey: id) != nil else { return }
        try writeVaultFile(vault)
    }

    private func readVaultFile() throws -> EncryptedVaultFile {
        guard FileManager.default.fileExists(atPath: vaultURL.path) else {
            return EncryptedVaultFile()
        }
        let data = try Data(contentsOf: vaultURL)
        do {
            return try JSONDecoder().decode(EncryptedVaultFile.self, from: data)
        } catch {
            throw SecretsVaultError.corruptedVault
        }
    }

    private func writeVaultFile(_ vault: EncryptedVaultFile) throws {
        let fm = FileManager.default
        let dir = vaultURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(vault)
        try data.write(to: vaultURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: vaultURL.path)
    }
}
