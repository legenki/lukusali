import CryptoKit
import Foundation
import Testing
@testable import RadarKit

/// Remembers every code a confirmCode closure was asked about.
actor CodeLog {
    private(set) var codes: [String] = []
    func add(_ code: String) { codes.append(code) }
}

struct PairingFlowTests {
    /// Runs the host on one end and the joiner on the other; each side answers its code with the given choice.
    func link(hostAccepts: Bool, joinerAccepts: Bool) async
        -> (host: Result<LinkedDevice, Error>, joiner: Result<LinkedDevice, Error>, codes: [String]) {
        let (hostEnd, joinerEnd) = await MemoryTransport.pair()
        let log = CodeLog()
        async let host = capture {
            guard case .pairHello(let joiner, let commitment) = try await hostEnd.receiveMessage() else {
                throw RadarError.protocolViolation
            }
            return try await PairingFlow.host(over: hostEnd, me: macInfo, joiner: joiner, commitment: commitment) { code, _ in
                await log.add(code)
                return hostAccepts
            }
        }
        async let joiner = capture {
            try await PairingFlow.join(over: joinerEnd, me: phoneInfo) { code, _ in
                await log.add(code)
                return joinerAccepts
            }
        }
        let results = await (host, joiner)
        return (results.0, results.1, await log.codes)
    }

    @Test(.timeLimit(.minutes(1))) func bothConfirmLinks() async throws {
        let result = await link(hostAccepts: true, joinerAccepts: true)
        let host = try result.host.get()
        let joiner = try result.joiner.get()
        #expect(host.id == "phone" && host.name == "iPhone")
        #expect(joiner.id == "mac" && joiner.name == "MacBook")
        #expect(host.keyData == joiner.keyData)
        #expect(result.codes.count == 2)
        #expect(result.codes.first == result.codes.last)
        #expect(result.codes.first?.count == 6)
    }

    @Test(.timeLimit(.minutes(1))) func hostCancels() async {
        let result = await link(hostAccepts: false, joinerAccepts: true)
        #expect(result.host.error as? RadarError == .cancelled)
        #expect(result.joiner.error as? RadarError == .cancelled)
    }

    @Test(.timeLimit(.minutes(1))) func joinerCancels() async {
        let result = await link(hostAccepts: true, joinerAccepts: false)
        #expect(result.host.error as? RadarError == .cancelled)
        #expect(result.joiner.error as? RadarError == .cancelled)
    }

    @Test(.timeLimit(.minutes(1))) func revealThatBreaksTheCommitmentIsRejected() async throws {
        let (hostEnd, joinerEnd) = await MemoryTransport.pair()
        let promised = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        let other = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        let nonce = Pairing.randomNonce()
        async let host = capture {
            try await PairingFlow.host(over: hostEnd, me: macInfo, joiner: phoneInfo,
                                       commitment: Pairing.commitment(publicKey: promised, nonce: nonce)) { _, _ in true }
        }
        guard case .pairKey = try await joinerEnd.receiveMessage() else { Issue.record("expected pairKey"); return }
        try await joinerEnd.send(.pairReveal(publicKey: other, nonce: nonce))
        #expect(await host.error as? RadarError == .protocolViolation)
    }

    @Test(.timeLimit(.minutes(1))) func wrongProofIsRejected() async throws {
        let (hostEnd, joinerEnd) = await MemoryTransport.pair()
        let publicKey = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        let nonce = Pairing.randomNonce()
        try await joinerEnd.send(.pairHello(device: phoneInfo, commitment: Pairing.commitment(publicKey: publicKey, nonce: nonce)))
        async let host = capture {
            guard case .pairHello(let joiner, let commitment) = try await hostEnd.receiveMessage() else {
                throw RadarError.protocolViolation
            }
            return try await PairingFlow.host(over: hostEnd, me: macInfo, joiner: joiner, commitment: commitment) { _, _ in true }
        }
        guard case .pairKey = try await joinerEnd.receiveMessage() else { Issue.record("expected pairKey"); return }
        try await joinerEnd.send(.pairReveal(publicKey: publicKey, nonce: nonce))
        try await joinerEnd.send(.pairConfirm(proof: Data(count: 32)))
        #expect(await host.error as? RadarError == .protocolViolation)
    }

    @Test(.timeLimit(.minutes(1))) func joinerDisconnectsWhileHostWaits() async throws {
        let (hostEnd, joinerEnd) = await MemoryTransport.pair()
        let publicKey = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        let nonce = Pairing.randomNonce()
        async let host = capture {
            try await PairingFlow.host(over: hostEnd, me: macInfo, joiner: phoneInfo,
                                       commitment: Pairing.commitment(publicKey: publicKey, nonce: nonce)) { _, _ in true }
        }
        guard case .pairKey = try await joinerEnd.receiveMessage() else { Issue.record("expected pairKey"); return }
        try await joinerEnd.send(.pairReveal(publicKey: publicKey, nonce: nonce))
        await joinerEnd.close()
        #expect(await host.error as? RadarError == .cancelled)
    }

    @Test(.timeLimit(.minutes(1))) func malformedHostKeyIsRejected() async throws {
        let (hostEnd, joinerEnd) = await MemoryTransport.pair()
        let asked = Counter()
        async let joiner = capture {
            try await PairingFlow.join(over: joinerEnd, me: phoneInfo) { _, _ in
                await asked.increment()
                return true
            }
        }
        guard case .pairHello = try await hostEnd.receiveMessage() else { Issue.record("expected pairHello"); return }
        try await hostEnd.send(.pairKey(device: macInfo, publicKey: Data([1, 2, 3]), nonce: Pairing.randomNonce()))
        #expect(await joiner.error as? RadarError == .protocolViolation)
        #expect(await asked.value == 0)
    }

    @Test(.timeLimit(.minutes(1))) func joinerWithTheHostsOwnIDIsRejected() async throws {
        let (hostEnd, joinerEnd) = await MemoryTransport.pair()
        let publicKey = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        let asked = Counter()
        let result = await capture {
            try await PairingFlow.host(over: hostEnd, me: macInfo, joiner: DeviceInfo(id: macInfo.id, name: "Impostor"),
                                       commitment: Pairing.commitment(publicKey: publicKey, nonce: Pairing.randomNonce())) { _, _ in
                await asked.increment()
                return true
            }
        }
        #expect(result.error as? RadarError == .protocolViolation)
        #expect(await asked.value == 0)
        // The host hung up without sending its key.
        await #expect(throws: RadarError.closed) { try await joinerEnd.receiveMessage() }
    }

    @Test(.timeLimit(.minutes(1))) func hostWithTheJoinersOwnIDIsRejected() async throws {
        let (hostEnd, joinerEnd) = await MemoryTransport.pair()
        let asked = Counter()
        async let joiner = capture {
            try await PairingFlow.join(over: joinerEnd, me: phoneInfo) { _, _ in
                await asked.increment()
                return true
            }
        }
        guard case .pairHello = try await hostEnd.receiveMessage() else { Issue.record("expected pairHello"); return }
        let hostKey = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        try await hostEnd.send(.pairKey(device: DeviceInfo(id: phoneInfo.id, name: "Impostor"), publicKey: hostKey,
                                        nonce: Pairing.randomNonce()))
        #expect(await joiner.error as? RadarError == .protocolViolation)
        #expect(await asked.value == 0)
    }

    @Test(.timeLimit(.minutes(1))) func oversizedLinkingMessageIsRejected() async throws {
        let (hostEnd, joinerEnd) = await MemoryTransport.pair()
        let huge = DeviceInfo(id: "phone", name: String(repeating: "x", count: RadarProtocol.maxPlainFrame))
        try await joinerEnd.send(.pairHello(device: huge, commitment: Data(count: 32)))
        await #expect(throws: RadarError.protocolViolation) { try await hostEnd.receiveMessage() }
    }
}
