import CryptoKit
import Foundation

/// Linking two devices: the host shows a code, the joiner types it.
/// The joiner commits to its key before it sees the host's key, so a device in the middle cannot pick keys
/// that make both codes match; the code is checked on the joiner and never sent.
public enum PairingFlow {
    public static func join(over transport: any FrameTransport, me: DeviceInfo,
                            enterCode: @Sendable (Int) async -> String?) async throws -> LinkedDevice {
        let privateKey = Curve25519.KeyAgreement.PrivateKey()
        let publicKey = privateKey.publicKey.rawRepresentation
        let nonce = Pairing.randomNonce()
        try await transport.send(.pairHello(device: me, commitment: Pairing.commitment(publicKey: publicKey, nonce: nonce)))
        guard case .pairKey(let host, let hostKey, let hostNonce) = try await transport.receiveMessage() else {
            throw RadarError.protocolViolation
        }
        try await transport.send(.pairReveal(publicKey: publicKey, nonce: nonce))
        let expected = Pairing.code(initiatorKey: hostKey, initiatorNonce: hostNonce, joinerKey: publicKey, joinerNonce: nonce)

        for attempt in 1...3 {
            guard let typed = await enterCode(attempt) else {
                try? await transport.send(.pairCancel)
                await transport.close()
                throw RadarError.cancelled
            }
            if typed == expected {
                let key = try Pairing.sharedKey(privateKey: privateKey, peerPublicKey: hostKey,
                                                initiatorNonce: hostNonce, joinerNonce: nonce)
                try await transport.send(.pairConfirm(proof: Pairing.proof(key: key, joinerID: me.id)))
                return LinkedDevice(id: host.id, name: host.name, key: key)
            }
        }
        try? await transport.send(.pairCancel)
        await transport.close()
        throw RadarError.wrongCode
    }

    public static func host(over transport: any FrameTransport, me: DeviceInfo, joiner: DeviceInfo, commitment: Data,
                            showCode: @Sendable (String, DeviceInfo) async -> Void) async throws -> LinkedDevice {
        let privateKey = Curve25519.KeyAgreement.PrivateKey()
        let publicKey = privateKey.publicKey.rawRepresentation
        let nonce = Pairing.randomNonce()
        try await transport.send(.pairKey(device: me, publicKey: publicKey, nonce: nonce))
        guard case .pairReveal(let joinerKey, let joinerNonce) = try await transport.receiveMessage() else {
            throw RadarError.protocolViolation
        }
        guard Pairing.commitment(publicKey: joinerKey, nonce: joinerNonce) == commitment else {
            await transport.close()
            throw RadarError.protocolViolation
        }
        await showCode(Pairing.code(initiatorKey: publicKey, initiatorNonce: nonce, joinerKey: joinerKey, joinerNonce: joinerNonce), joiner)
        let key = try Pairing.sharedKey(privateKey: privateKey, peerPublicKey: joinerKey,
                                        initiatorNonce: nonce, joinerNonce: joinerNonce)
        let answer: RadarMessage
        do {
            answer = try await transport.receiveMessage()
        } catch RadarError.closed {
            throw RadarError.cancelled
        }
        switch answer {
        case .pairConfirm(let proof) where proof == Pairing.proof(key: key, joinerID: joiner.id):
            return LinkedDevice(id: joiner.id, name: joiner.name, key: key)
        case .pairCancel:
            await transport.close()
            throw RadarError.cancelled
        default:
            await transport.close()
            throw RadarError.protocolViolation
        }
    }
}
