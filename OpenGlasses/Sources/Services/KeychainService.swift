import Foundation
import os
import Security

/// Thin wrapper around the iOS Keychain for storing small secrets — provider
/// API keys, auth tokens, and secret-bearing config blobs (e.g. the saved-model
/// list, whose `apiKey` fields would otherwise sit in plaintext UserDefaults and
/// land in unencrypted device backups).
///
/// Items use `kSecClassGenericPassword`, scoped to this device only and readable
/// `AfterFirstUnlock`. That means background LLM/TTS requests can still read keys
/// while the device is locked (after the first post-boot unlock), but the secrets
/// never sync to iCloud and never leave the device in an iTunes/Finder backup.
///
/// This mirrors the Keychain pattern already used by `ConversationEncryptionService`
/// (same `storageService` identifier, distinct accounts). API-key items intentionally use a
/// looser accessibility class than the conversation key (no `.userPresence`) so they
/// work unattended.
enum KeychainService {

    /// **Storage key, not a product name.** The Keychain `kSecAttrService` every item here is
    /// filed under — every stored provider API key, auth token and secret-bearing config blob.
    /// It happens to be spelled like the app's old name; that is history, not branding.
    ///
    /// **Never change this value** (including in a rename): the Keychain looks items up by it, so
    /// a new value silently loses every stored API key on the next launch, and the wearer has to
    /// re-enter all of them. `ConversationEncryptionService` files its key under the same service.
    /// Pinned by `StorageIdentifierGuardTests`.
    static let storageService = "OpenGlasses"

    /// Accessibility classes a caller may pick from, both this device only (never backed up, never
    /// synced to iCloud). `afterFirstUnlock` (readable after the first unlock following a reboot)
    /// is the default because background LLM/TTS requests read their keys unattended. `whenUnlocked` is the stricter
    /// class required for clinical credentials, which are only ever read for a foreground export
    /// and so must not be readable on a locked device.
    enum Accessibility {
        case afterFirstUnlockThisDeviceOnly
        case whenUnlockedThisDeviceOnly

        var attribute: CFString {
            switch self {
            case .afterFirstUnlockThisDeviceOnly: return kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            case .whenUnlockedThisDeviceOnly: return kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            }
        }
    }

    /// Failures a caller has to tell apart. `unavailable` means protected data is not readable
    /// right now — the item may well exist, so the caller must defer rather than conclude the
    /// secret is absent and act on that.
    enum KeychainError: Error, Equatable {
        case unavailable(OSStatus)
        case readFailed(OSStatus)
        case writeFailed(OSStatus)
        case deleteFailed(OSStatus)

        var status: OSStatus {
            switch self {
            case .unavailable(let status), .readFailed(let status),
                 .writeFailed(let status), .deleteFailed(let status): return status
            }
        }

        /// The status to log for anything thrown here.
        static func status(of error: Error) -> Int { Int((error as? KeychainError)?.status ?? errSecParam) }
    }

    /// Statuses that mean "the device is locked / the item is not accessible right now" rather
    /// than "there is nothing stored".
    private static func isUnavailable(_ status: OSStatus) -> Bool {
        status == errSecInteractionNotAllowed || status == errSecAuthFailed
    }

    // MARK: - The Keychain calls

    /// The four Security framework calls every read and write here goes through, as values so a
    /// test can stand in a Keychain that is locked, refuses writes or is missing (an unsigned
    /// simulator build answers `errSecMissingEntitlement` to all four). The app only ever uses
    /// `.system`.
    struct ItemCalls {
        var copyMatching: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus
        var add: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus
        var update: (CFDictionary, CFDictionary) -> OSStatus
        var delete: (CFDictionary) -> OSStatus

        static let system = ItemCalls(copyMatching: SecItemCopyMatching, add: SecItemAdd,
                                      update: SecItemUpdate, delete: SecItemDelete)
    }

    private static let currentItemCalls = OSAllocatedUnfairLock(uncheckedState: ItemCalls.system)

    private static var itemCalls: ItemCalls { currentItemCalls.withLockUnchecked { $0 } }

    /// For tests: every later call goes to `calls`. Counts as a write, so nothing decoded from the
    /// store it replaces is served as current.
    static func replaceItemCalls(with calls: ItemCalls) {
        currentItemCalls.withLockUnchecked { $0 = calls }
        noteWrite()
    }

    // MARK: - Write generation

    /// Advances after every write or delete made through this type, once the Keychain call has
    /// returned. A replacement the Keychain refused changed nothing, so it does not count: a copy
    /// read before it is still what is stored. A reader that keeps a decoded copy of an item (see `Config.savedModels`) notes
    /// the generation *before* it reads and treats the copy as current only while the generation
    /// is unchanged, so a write that lands mid-read is never mistaken for the value it replaced.
    static var writeGeneration: UInt64 { generation.withLock { $0 } }

    private static let generation = OSAllocatedUnfairLock<UInt64>(initialState: 0)

    private static func noteWrite() {
        generation.withLock { $0 &+= 1 }
    }

    // MARK: - Throwing Data

    /// Read raw data, distinguishing "no item" (`nil`) from "cannot read right now" (throws
    /// `.unavailable`). Prefer this over ``data(for:)`` wherever absence and lock must not be
    /// conflated.
    static func readData(for key: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: storageService,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = itemCalls.copyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? Data
        case errSecItemNotFound: return nil
        default:
            throw isUnavailable(status) ? KeychainError.unavailable(status) : KeychainError.readFailed(status)
        }
    }

    /// Store raw data under an explicit accessibility class. Empty data deletes the item.
    static func writeData(_ data: Data, for key: String, accessibility: Accessibility) throws {
        defer { noteWrite() }
        try deleteItem(key)
        guard !data.isEmpty else { return }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: storageService,
            kSecAttrAccount as String: key,
            kSecValueData as String: data,
            kSecAttrAccessible as String: accessibility.attribute,
        ]
        let status = itemCalls.add(query as CFDictionary, nil)
        guard status != errSecSuccess else { return }
        throw isUnavailable(status) ? KeychainError.unavailable(status) : KeychainError.writeFailed(status)
    }

    /// Replace a nonempty item without a delete/add gap. Monotonic security state such as an
    /// accepted office generation must survive a crash during replacement; deleting first could
    /// make an older signed message look new after relaunch.
    static func upsertDataAtomically(_ data: Data, for key: String,
                                     accessibility: Accessibility) throws {
        guard !data.isEmpty else { throw KeychainError.writeFailed(errSecParam) }
        let lookup: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: storageService,
            kSecAttrAccount as String: key,
        ]
        let changes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: accessibility.attribute,
        ]
        let updated = itemCalls.update(lookup as CFDictionary, changes as CFDictionary)
        if updated == errSecSuccess { return noteWrite() }
        if updated != errSecItemNotFound {
            throw isUnavailable(updated) ? KeychainError.unavailable(updated) : KeychainError.writeFailed(updated)
        }
        let insertion = lookup.merging(changes) { _, new in new }
        let added = itemCalls.add(insertion as CFDictionary, nil)
        if added == errSecSuccess { return noteWrite() }
        if added == errSecDuplicateItem {
            let retried = itemCalls.update(lookup as CFDictionary, changes as CFDictionary)
            if retried == errSecSuccess { return noteWrite() }
            throw isUnavailable(retried) ? KeychainError.unavailable(retried) : KeychainError.writeFailed(retried)
        }
        throw isUnavailable(added) ? KeychainError.unavailable(added) : KeychainError.writeFailed(added)
    }

    /// Remove an item, throwing on anything other than success or a missing item.
    static func deleteItem(_ key: String) throws {
        defer { noteWrite() }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: storageService,
            kSecAttrAccount as String: key,
        ]
        let status = itemCalls.delete(query as CFDictionary)
        guard status != errSecSuccess, status != errSecItemNotFound else { return }
        throw isUnavailable(status) ? KeychainError.unavailable(status) : KeychainError.deleteFailed(status)
    }

    // MARK: - Data

    /// Read raw data for a key, or `nil` if the item does not exist.
    static func data(for key: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: storageService,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = itemCalls.copyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else {
            if status != errSecItemNotFound {
                // The account name is omitted, not hashed: it comes from a small fixed dictionary
                // of provider names, so a fingerprint would not anonymise it, and naming it would
                // say which credentials this wearer holds.
                PrivacyLog.keychainFailed(.read, status: Int(status))
            }
            return nil
        }
        return result as? Data
    }

    /// Store raw data for a key. Passing `nil` or empty data deletes the item.
    /// Returns `true` on success (including the delete-on-empty case).
    ///
    /// Replaces in place, never delete-then-add: a phone that has not been unlocked since it
    /// restarted can allow the delete and refuse the add, which lost the stored value.
    @discardableResult
    static func setData(_ data: Data?, for key: String) -> Bool {
        guard let data, !data.isEmpty else {
            delete(key)
            return true
        }
        do {
            try upsertDataAtomically(data, for: key, accessibility: .afterFirstUnlockThisDeviceOnly)
            return true
        } catch {
            PrivacyLog.keychainFailed(.write, status: KeychainError.status(of: error))
            return false
        }
    }

    // MARK: - String

    /// Read a UTF-8 string for a key, or `nil` if the item does not exist.
    static func string(for key: String) -> String? {
        guard let data = data(for: key) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Store a UTF-8 string for a key. Passing `nil` or an empty string deletes
    /// the item (matching the "empty means cleared" semantics of the old
    /// UserDefaults-backed getters). Returns `true` on success.
    @discardableResult
    static func setString(_ value: String?, for key: String) -> Bool {
        guard let value, !value.isEmpty else { return delete(key) }
        return setData(Data(value.utf8), for: key)
    }

    // MARK: - Delete

    /// Remove the item for a key. Returns `true` if it was removed or did not exist.
    @discardableResult
    static func delete(_ key: String) -> Bool {
        defer { noteWrite() }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: storageService,
            kSecAttrAccount as String: key,
        ]
        let status = itemCalls.delete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
