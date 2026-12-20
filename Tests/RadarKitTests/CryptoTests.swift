import CryptoKit
import Foundation
import Testing
@testable import RadarKit

struct CryptoTests {
    @Test func codeIsSixDigitsAndDependsOnEveryInput() {
        let code = Pairing.code(initiatorKey: Data([1]), initiatorNonce: Data([2]), joinerKey: Data([3]), joinerNonce: Data([4]))
        #expect(code.count == 6)
        #expect(code.allSatisfy { $0.isNumber })
        #expect(code == Pairing.code(initiatorKey: Data([1]), initiatorNonce: Data([2]), joinerKey: Data([3]), joinerNonce: Data([4])))
        #expect(code != Pairing.code(initiatorKey: Data([1]), initiatorNonce: Data([2]), joinerKey: Data([3]), joinerNonce: Data([5])))
    }

    @Test func commitmentBindsKeyAndNonce() {
        let a = Pairing.commitment(publicKey: Data([1, 2]), nonce: Data([3]))
        #expect(a == Pairing.commitment(publicKey: Data([1, 2]), nonce: Data([3])))
        #expect(a != Pairing.commitment(publicKey: Data([1, 3]), nonce: Data([3])))
        #expect(a != Pairing.commitment(publicKey: Data([1, 2]), nonce: Data([4])))
    }

    @Test func bothSidesDeriveTheSameLinkKey() throws {
        let host = Curve25519.KeyAgreement.PrivateKey()
        let joiner = Curve25519.KeyAgreement.PrivateKey()
        let hostNonce = Pairing.randomNonce()
        let joinerNonce = Pairing.randomNonce()
        let a = try Pairing.sharedKey(privateKey: host, peerPublicKey: joiner.publicKey.rawRepresentation,
                                      initiatorNonce: hostNonce, joinerNonce: joinerNonce)
        let b = try Pairing.sharedKey(privateKey: joiner, peerPublicKey: host.publicKey.rawRepresentation,
                                      initiatorNonce: hostNonce, joinerNonce: joinerNonce)
        #expect(a.data == b.data)
        #expect(a.data.count == 32)
    }

    @Test func linkedDeviceKeepsItsKey() throws {
        let key = SymmetricKey(size: .bits256)
        let device = LinkedDevice(id: "mac", name: "MacBook", key: key)
        let decoded = try JSONDecoder().decode(LinkedDevice.self, from: JSONEncoder().encode(device))
        #expect(decoded == device)
        #expect(decoded.key.data == key.data)
    }

    @Test func recordsTravelBothWays() async throws {
        let (client, server) = await sessionPair()
        try await client.send(.listRequest)
        #expect(try await server.receiveMessage() == .listRequest)
        try await server.send(.chunk(Data([5, 6])))
        #expect(try await client.receive() == .chunk(Data([5, 6])))
        try await client.send(.coverRequest(bookID: "a"))
        #expect(try await server.receiveMessage() == .coverRequest(bookID: "a"))
    }

    @Test func wrongKeyIsRejected() async throws {
        let (client, server) = await sessionPair(serverLinkKey: SymmetricKey(size: .bits256))
        try await client.send(.listRequest)
        await #expect(throws: RadarError.notLinked) { try await server.receive() }
    }

    @Test func forgedFrameIsRejected() async throws {
        let (clientEnd, serverEnd) = await MemoryTransport.pair()
        let server = SecureSession(transport: serverEnd, peer: phoneInfo,
                                   sendKey: SymmetricKey(size: .bits256), receiveKey: SymmetricKey(size: .bits256))
        try await clientEnd.send(Data(repeating: 0, count: 40))
        await #expect(throws: RadarError.notLinked) { try await server.receive() }
    }

    @Test func closingWakesTheOtherSide() async throws {
        let (client, server) = await sessionPair()
        async let received = capture { try await server.receive() }
        await client.close()
        #expect(await received.error as? RadarError == .closed)
    }
}
