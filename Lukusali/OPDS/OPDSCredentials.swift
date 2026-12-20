import Foundation
import Security

/// Sign-in details for OPDS servers, kept in the Keychain per host (feeds, search and
/// downloads of one catalog normally share a host).
nonisolated enum OPDSCredentials {
    struct Login: Codable, Sendable { var user: String; var password: String }

    private static let service = "app.lukusali.reader.opds"

    static func login(for url: URL) -> Login? {
        guard let host = url.host() else { return nil }
        var query = base(host)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(Login.self, from: data)
    }

    static func save(_ login: Login, for url: URL) {
        guard let host = url.host(), let data = try? JSONEncoder().encode(login) else { return }
        SecItemDelete(base(host) as CFDictionary)
        var item = base(host)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }

    static func remove(for url: URL) {
        guard let host = url.host() else { return }
        SecItemDelete(base(host) as CFDictionary)
    }

    /// Basic authorization header value, if a login is saved for this URL's host.
    static func authorization(for url: URL) -> String? {
        guard let l = login(for: url) else { return nil }
        return "Basic " + Data("\(l.user):\(l.password)".utf8).base64EncodedString()
    }

    private static func base(_ host: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: host]
    }
}

nonisolated enum OPDSError: LocalizedError {
    case needsLogin(hadLogin: Bool)
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .needsLogin(let had):
            had ? String(localized: "The user name or password wasn't accepted.")
                : String(localized: "This catalog requires you to sign in.")
        case .http(let code):
            String(localized: "The server responded with an error (HTTP \(code)).")
        }
    }
}
