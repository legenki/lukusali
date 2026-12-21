import Foundation

/// The greeting between linked devices. Both send a fresh nonce, so every connection gets new keys.
/// A device without the link key cannot read or write anything after the greeting.
/// On success the returned session owns the transport; on any error the transport is closed.
public enum Handshake {
    public static func connect(over transport: any FrameTransport, me: DeviceInfo, link: LinkedDevice) async throws -> SecureSession {
        do {
            let nonce = Pairing.randomNonce()
            try await transport.send(.hello(device: me, nonce: nonce))
            let answer = try await transport.receiveMessage()
            // The other device has no link for this one: it was unlinked there, or linking finished on one side only.
            if case .error(.notLinked, _) = answer { throw RadarError.notLinked }
            guard case .hello(let peer, let peerNonce) = answer else {
                throw RadarError.protocolViolation
            }
            guard peer.id == link.id else { throw RadarError.unknownPeer }
            let keys = SessionKeys(linkKey: link.key, clientNonce: nonce, serverNonce: peerNonce)
            return SecureSession(transport: transport, peer: peer, sendKey: keys.clientToServer, receiveKey: keys.serverToClient)
        } catch {
            await transport.close()
            throw error
        }
    }

    public static func accept(over transport: any FrameTransport, me: DeviceInfo, client: DeviceInfo, clientNonce: Data,
                              lookup: @Sendable (String) -> LinkedDevice?) async throws -> SecureSession {
        do {
            guard let link = lookup(client.id) else {
                try? await transport.send(.error(code: .notLinked, message: ""))
                throw RadarError.unknownPeer
            }
            let nonce = Pairing.randomNonce()
            try await transport.send(.hello(device: me, nonce: nonce))
            let keys = SessionKeys(linkKey: link.key, clientNonce: clientNonce, serverNonce: nonce)
            return SecureSession(transport: transport, peer: client, sendKey: keys.serverToClient, receiveKey: keys.clientToServer)
        } catch {
            await transport.close()
            throw error
        }
    }
}
