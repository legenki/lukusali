import Foundation
import os
import RadarKit
import Security

nonisolated protocol LinkedDeviceStore: Sendable {
    func all() -> [LinkedDevice]
    func save(_ device: LinkedDevice) throws
    func remove(id: String) throws
}

nonisolated struct KeychainError: Error {
    let status: OSStatus

    private static let log = Logger(subsystem: "app.lukusali", category: "radar")

    /// Logs the status, so a failure such as errSecMissingEntitlement (-34018, a build not signed with a team)
    /// can be told apart from others.
    init(status: OSStatus) {
        self.status = status
        Self.log.error("Linked devices Keychain call failed: OSStatus \(status, privacy: .public)")
    }
}

/// Linked devices and their keys, in the data protection Keychain, never synchronized to other devices.
/// Every query, add, update and delete uses `query`, so all of them carry `kSecUseDataProtectionKeychain`.
nonisolated struct KeychainLinkedDeviceStore: LinkedDeviceStore {
    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.lukusali.radar",
            kSecAttrAccount as String: "linked-devices",
            // On macOS, use the data protection keychain like iOS, so the accessibility attribute applies and items
            // are not tied to the code signature of the legacy login keychain. No effect on iOS.
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    func all() -> [LinkedDevice] {
        ((try? load()) ?? []).sorted { $0.name < $1.name }
    }

    /// Returns [] only when nothing is stored; any other failure throws so callers never overwrite a real list.
    private func load() throws -> [LinkedDevice] {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
        return try JSONDecoder().decode([LinkedDevice].self, from: data)
    }

    func save(_ device: LinkedDevice) throws {
        var devices = try load().filter { $0.id != device.id }
        devices.append(device)
        try write(devices)
    }

    func remove(id: String) throws {
        try write(try load().filter { $0.id != id })
    }

    private func write(_ devices: [LinkedDevice]) throws {
        guard !devices.isEmpty else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
            return
        }
        let data = try JSONEncoder().encode(devices)
        let updateStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else { throw KeychainError(status: updateStatus) }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecAttrSynchronizable as String] = false
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }
}
