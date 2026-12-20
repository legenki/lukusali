import CryptoKit
import Foundation

public enum Pairing {
    public static func randomNonce() -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<32).map { _ in UInt8.random(in: 0...255, using: &generator) })
    }

    /// Hides the joiner's key until the host has sent its own.
    public static func commitment(publicKey: Data, nonce: Data) -> Data {
        Data(SHA256.hash(data: Data("lukusali-commit-v1".utf8) + publicKey + nonce))
    }

    /// The six digits a person compares: equal on both devices only if no one sat in between.
    public static func code(initiatorKey: Data, initiatorNonce: Data, joinerKey: Data, joinerNonce: Data) -> String {
        let digest = Data(SHA256.hash(data: Data("lukusali-code-v1".utf8) + initiatorKey + initiatorNonce + joinerKey + joinerNonce))
        let number = digest.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return String(format: "%06u", number % 1_000_000)
    }

    public static func sharedKey(privateKey: Curve25519.KeyAgreement.PrivateKey, peerPublicKey: Data,
                                 initiatorNonce: Data, joinerNonce: Data) throws -> SymmetricKey {
        let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublicKey)
        let secret = try privateKey.sharedSecretFromKeyAgreement(with: peer)
        return secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: initiatorNonce + joinerNonce,
                                              sharedInfo: Data("lukusali-link-v1".utf8), outputByteCount: 32)
    }

    /// Proves to the peer that this device's person confirmed the code and that it holds the same key.
    public static func proof(key: SymmetricKey, deviceID: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data("lukusali-confirm-v1:\(deviceID)".utf8), using: key))
    }
}

/// Fresh keys for one connection, one per direction.
public struct SessionKeys: Sendable {
    public let clientToServer: SymmetricKey
    public let serverToClient: SymmetricKey

    public init(linkKey: SymmetricKey, clientNonce: Data, serverNonce: Data) {
        let salt = clientNonce + serverNonce
        clientToServer = HKDF<SHA256>.deriveKey(inputKeyMaterial: linkKey, salt: salt,
                                                info: Data("lukusali-c2s-v1".utf8), outputByteCount: 32)
        serverToClient = HKDF<SHA256>.deriveKey(inputKeyMaterial: linkKey, salt: salt,
                                                info: Data("lukusali-s2c-v1".utf8), outputByteCount: 32)
    }
}

extension SymmetricKey {
    public var data: Data { withUnsafeBytes { Data($0) } }
}

/// Another device of the same person, linked with a code.
public struct LinkedDevice: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var keyData: Data

    public init(id: String, name: String, key: SymmetricKey) {
        self.id = id
        self.name = name
        self.keyData = key.data
    }

    public var key: SymmetricKey { SymmetricKey(data: keyData) }
}
