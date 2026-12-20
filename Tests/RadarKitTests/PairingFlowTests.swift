import CryptoKit
import Foundation
import Testing
@testable import RadarKit

struct PairingFlowTests {
    /// Runs the host on one end and the joiner on the other. `typed` gets the shown code and the attempt number.
    func link(typed: @escaping @Sendable (String, Int) -> String?) async
        -> (host: Result<LinkedDevice, Error>, joiner: Result<LinkedDevice, Error>, attempts: Int) {
        let (hostEnd, joinerEnd) = await MemoryTransport.pair()
        let shown = CodeBox()
        let attempts = Counter()
        async let host = capture {
            guard case .pairHello(let joiner, let commitment) = try await hostEnd.receiveMessage() else {
                throw RadarError.protocolViolation
            }
            return try await PairingFlow.host(over: hostEnd, me: macInfo, joiner: joiner, commitment: commitment) { code, _ in
                await shown.set(code)
            }
        }
        async let joiner = capture {
            try await PairingFlow.join(over: joinerEnd, me: phoneInfo) { attempt in
                await attempts.increment()
                return typed(await shown.wait(), attempt)
            }
        }
        let results = await (host, joiner)
        return (results.0, results.1, await attempts.value)
    }

    @Test func rightCodeLinksBothDevices() async throws {
        let result = await link { code, _ in code }
        let host = try result.host.get()
        let joiner = try result.joiner.get()
        #expect(host.id == "phone" && host.name == "iPhone")
        #expect(joiner.id == "mac" && joiner.name == "MacBook")
        #expect(host.keyData == joiner.keyData)
        #expect(result.attempts == 1)
    }

    @Test func secondAttemptCanSucceed() async throws {
        let result = await link { code, attempt in attempt == 1 ? (code == "000000" ? "111111" : "000000") : code }
        #expect(try result.host.get().keyData == result.joiner.get().keyData)
        #expect(result.attempts == 2)
    }

    @Test func threeWrongCodesCancel() async {
        let result = await link { code, _ in code == "000000" ? "111111" : "000000" }
        #expect(result.joiner.error as? RadarError == .wrongCode)
        #expect(result.host.error as? RadarError == .cancelled)
        #expect(result.attempts == 3)
    }

    @Test func cancellingStopsBothSides() async {
        let result = await link { _, _ in nil }
        #expect(result.joiner.error as? RadarError == .cancelled)
        #expect(result.host.error as? RadarError == .cancelled)
    }

    @Test func revealThatBreaksTheCommitmentIsRejected() async throws {
        let (hostEnd, joinerEnd) = await MemoryTransport.pair()
        let promised = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        let other = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        let nonce = Pairing.randomNonce()
        async let host = capture {
            try await PairingFlow.host(over: hostEnd, me: macInfo, joiner: phoneInfo,
                                       commitment: Pairing.commitment(publicKey: promised, nonce: nonce)) { _, _ in }
        }
        guard case .pairKey = try await joinerEnd.receiveMessage() else { Issue.record("expected pairKey"); return }
        try await joinerEnd.send(.pairReveal(publicKey: other, nonce: nonce))
        #expect(await host.error as? RadarError == .protocolViolation)
    }
}
