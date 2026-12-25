import CryptoKit
import Foundation
import Security

enum PatchKeyStore {
    private static let service = "com.apple.mobile.MobileHouseArrest.patch-keys"
    private static let deviceKeyService = "com.apple.mobile.MobileHouseArrest.patchhub-device-key.v1"
    private static let receiptService = "com.apple.mobile.MobileHouseArrest.patchhub-manifest-receipts.v1"
    private static let unlockedThisDevice = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

    static func account(for summary: PatchPackageSummary) -> String {
        let fingerprint = summary.keyFingerprint.map { String(format: "%02x", $0) }.joined()
        return "\(summary.packageID.uuidString).\(fingerprint)"
    }

    static func store(_ contentKey: Data, for summary: PatchPackageSummary) throws {
        guard contentKey.count == 32,
              Data(SHA256.hash(data: contentKey)) == summary.keyFingerprint else {
            throw PatchPackageError.keychainFailed
        }
        try write(contentKey, service: service, account: account(for: summary))
    }

    static func load(for summary: PatchPackageSummary) throws -> Data? {
        guard let data = try read(service: service, account: account(for: summary)) else { return nil }
        guard data.count == 32,
              Data(SHA256.hash(data: data)) == summary.keyFingerprint else {
            throw PatchPackageError.keychainFailed
        }
        return data
    }

    static func delete(for summary: PatchPackageSummary) throws {
        try delete(service: service, account: account(for: summary))
    }

    static func deviceKeyAgreementPrivateKey() throws -> P256.KeyAgreement.PrivateKey {
        let account = "p256-key-agreement"
        if let raw = try read(service: deviceKeyService, account: account) {
            do { return try P256.KeyAgreement.PrivateKey(rawRepresentation: raw) }
            catch { throw PatchPackageError.keychainFailed }
        }
        let generated = P256.KeyAgreement.PrivateKey()
        do {
            try write(generated.rawRepresentation, service: deviceKeyService, account: account)
            return generated
        } catch {
            // Another concurrent activation may have won the first-write race.
            if let raw = try? read(service: deviceKeyService, account: account),
               let existing = try? P256.KeyAgreement.PrivateKey(rawRepresentation: raw) {
                return existing
            }
            throw PatchPackageError.keychainFailed
        }
    }

    static func storeVerifiedReceipt(_ receipt: Data, for itemID: String) throws {
        guard !receipt.isEmpty, receipt.count <= 16 * 1024 else { throw PatchPackageError.keychainFailed }
        try write(receipt, service: receiptService, account: receiptAccount(for: itemID))
    }

    static func loadVerifiedReceipt(for itemID: String) throws -> Data? {
        try read(service: receiptService, account: receiptAccount(for: itemID))
    }

    static func deleteVerifiedReceipt(for itemID: String) throws {
        try delete(service: receiptService, account: receiptAccount(for: itemID))
    }

    private static func receiptAccount(for itemID: String) -> String {
        SHA256.hash(data: Data(itemID.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func read(service: String, account: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw PatchPackageError.keychainFailed
        }
        return data
    }

    private static func write(_ data: Data, service: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: unlockedThisDevice
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw PatchPackageError.keychainFailed }
        var item = query
        attributes.forEach { item[$0.key] = $0.value }
        let addStatus = SecItemAdd(item as CFDictionary, nil)
        guard addStatus == errSecSuccess || addStatus == errSecDuplicateItem else {
            throw PatchPackageError.keychainFailed
        }
        if addStatus == errSecDuplicateItem {
            let retry = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            guard retry == errSecSuccess else { throw PatchPackageError.keychainFailed }
        }
    }

    private static func delete(service: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw PatchPackageError.keychainFailed
        }
    }
}
