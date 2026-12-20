import Foundation
import RadarKit
import Security

nonisolated protocol LinkedDeviceStore: Sendable {
    func all() -> [LinkedDevice]
    func save(_ device: LinkedDevice) throws
    func remove(id: String) throws
}

nonisolated struct KeychainError: Error {
    let status: OSStatus
}

/// Linked devices and their keys, in the Keychain, never synchronized to other devices.
nonisolated struct KeychainLinkedDeviceStore: LinkedDeviceStore {
    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.lukusali.radar",
            kSecAttrAccount as String: "linked-devices",
        ]
    }

    func all() -> [LinkedDevice] {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return [] }
        return ((try? JSONDecoder().decode([LinkedDevice].self, from: data)) ?? []).sorted { $0.name < $1.name }
    }

    func save(_ device: LinkedDevice) throws {
        var devices = all().filter { $0.id != device.id }
        devices.append(device)
        try write(devices)
    }

    func remove(id: String) throws {
        try write(all().filter { $0.id != id })
    }

    private func write(_ devices: [LinkedDevice]) throws {
        SecItemDelete(query as CFDictionary)
        guard !devices.isEmpty else { return }
        var item = query
        item[kSecValueData as String] = try JSONEncoder().encode(devices)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecAttrSynchronizable as String] = false
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }
}
