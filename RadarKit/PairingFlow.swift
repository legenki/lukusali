import CryptoKit
import Foundation

/// Linking two devices: both show the same six digits and the person taps Match on each.
/// The joiner commits to its key before it sees the host's key, so a device in the middle cannot pick keys
/// that make both codes match. Each side links only after its own person confirmed and the peer proved the same key.
public enum PairingFlow {
    public static func join(over transport: any FrameTransport, me: DeviceInfo,
                            confirmCode: @Sendable (String, DeviceInfo) async -> Bool) async throws -> LinkedDevice {
        do {
            let privateKey = Curve25519.KeyAgreement.PrivateKey()
            let publicKey = privateKey.publicKey.rawRepresentation
            let nonce = Pairing.randomNonce()
            try await transport.send(.pairHello(device: me, commitment: Pairing.commitment(publicKey: publicKey, nonce: nonce)))
            // A host with this device's own ID could reflect this device's proof back to it.
            guard case .pairKey(let host, let hostKey, let hostNonce) = try await transport.receiveMessage(),
                  host.id != me.id else {
                throw RadarError.protocolViolation
            }
            try checkKey(hostKey)
            try await transport.send(.pairReveal(publicKey: publicKey, nonce: nonce))
            let key = try Pairing.sharedKey(privateKey: privateKey, peerPublicKey: hostKey,
                                            initiatorNonce: hostNonce, joinerNonce: nonce)
            let code = Pairing.code(initiatorKey: hostKey, initiatorNonce: hostNonce, joinerKey: publicKey, joinerNonce: nonce)
            return try await finish(over: transport, me: me, peer: host, key: key, code: code, confirmCode: confirmCode)
        } catch {
            await transport.close()
            throw error
        }
    }

    public static func host(over transport: any FrameTransport, me: DeviceInfo, joiner: DeviceInfo, commitment: Data,
                            confirmCode: @Sendable (String, DeviceInfo) async -> Bool) async throws -> LinkedDevice {
        do {
            // A joiner with this device's own ID could reflect this device's proof back to it.
            guard joiner.id != me.id else { throw RadarError.protocolViolation }
            let privateKey = Curve25519.KeyAgreement.PrivateKey()
            let publicKey = privateKey.publicKey.rawRepresentation
            let nonce = Pairing.randomNonce()
            try await transport.send(.pairKey(device: me, publicKey: publicKey, nonce: nonce))
            let reveal: RadarMessage
            do {
                reveal = try await transport.receiveMessage()
            } catch RadarError.closed {
                throw RadarError.cancelled
            }
            guard case .pairReveal(let joinerKey, let joinerNonce) = reveal,
                  Pairing.commitment(publicKey: joinerKey, nonce: joinerNonce) == commitment else {
                throw RadarError.protocolViolation
            }
            try checkKey(joinerKey)
            let key = try Pairing.sharedKey(privateKey: privateKey, peerPublicKey: joinerKey,
                                            initiatorNonce: nonce, joinerNonce: joinerNonce)
            let code = Pairing.code(initiatorKey: publicKey, initiatorNonce: nonce, joinerKey: joinerKey, joinerNonce: joinerNonce)
            return try await finish(over: transport, me: me, peer: joiner, key: key, code: code, confirmCode: confirmCode)
        } catch {
            await transport.close()
            throw error
        }
    }

    private static func checkKey(_ raw: Data) throws {
        guard (try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: raw)) != nil else {
            throw RadarError.protocolViolation
        }
    }

    /// Asks this side's person, then trades proofs. Both sides send before they receive, so neither waits on the other.
    private static func finish(over transport: any FrameTransport, me: DeviceInfo, peer: DeviceInfo, key: SymmetricKey,
                               code: String, confirmCode: @Sendable (String, DeviceInfo) async -> Bool) async throws -> LinkedDevice {
        guard await confirmCode(code, peer) else {
            try? await transport.send(.pairCancel)
            throw RadarError.cancelled
        }
        let answer: RadarMessage
        do {
            // The peer may have cancelled and hung up already; its pairCancel can still be waiting to be read.
            do {
                try await transport.send(.pairConfirm(proof: Pairing.proof(key: key, deviceID: me.id)))
            } catch RadarError.closed {}
            answer = try await transport.receiveMessage()
        } catch RadarError.closed {
            throw RadarError.cancelled
        }
        switch answer {
        case .pairConfirm(let proof) where proof == Pairing.proof(key: key, deviceID: peer.id):
            return LinkedDevice(id: peer.id, name: peer.name, key: key)
        case .pairCancel:
            throw RadarError.cancelled
        default:
            throw RadarError.protocolViolation
        }
    }
}
