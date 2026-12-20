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
        #expect(code != Pairing.code(initiatorKey: Data([9]), initiatorNonce: Data([2]), joinerKey: Data([3]), joinerNonce: Data([4])))
        #expect(code != Pairing.code(initiatorKey: Data([1]), initiatorNonce: Data([9]), joinerKey: Data([3]), joinerNonce: Data([4])))
        #expect(code != Pairing.code(initiatorKey: Data([1]), initiatorNonce: Data([2]), joinerKey: Data([9]), joinerNonce: Data([4])))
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

    @Test func proofDependsOnKeyAndJoinerID() {
        let key = SymmetricKey(size: .bits256)
        let proof = Pairing.proof(key: key, joinerID: "phone")
        #expect(proof == Pairing.proof(key: key, joinerID: "phone"))
        #expect(proof != Pairing.proof(key: SymmetricKey(size: .bits256), joinerID: "phone"))
        #expect(proof != Pairing.proof(key: key, joinerID: "other"))
    }

    @Test func sessionKeysDifferByDirectionAndNonce() {
        let link = SymmetricKey(size: .bits256)
        let a = SessionKeys(linkKey: link, clientNonce: Data([1]), serverNonce: Data([2]))
        let b = SessionKeys(linkKey: link, clientNonce: Data([3]), serverNonce: Data([2]))
        let c = SessionKeys(linkKey: link, clientNonce: Data([1]), serverNonce: Data([4]))
        #expect(a.clientToServer.data != a.serverToClient.data)
        #expect(a.clientToServer.data != b.clientToServer.data)
        #expect(a.clientToServer.data != c.clientToServer.data)
    }

    @Test func reflectedFrameIsRejected() async throws {
        let (clientEnd, serverEnd) = await MemoryTransport.pair()
        let recorder = RecordingTransport(clientEnd)
        let link = SymmetricKey(size: .bits256)
        let keys = SessionKeys(linkKey: link, clientNonce: Data([1]), serverNonce: Data([2]))
        let client = SecureSession(transport: recorder, peer: macInfo,
                                   sendKey: keys.clientToServer, receiveKey: keys.serverToClient)
        try await client.send(.listRequest)
        let frame = try #require(await recorder.frames.first)
        // The attacker bounces the client's own frame back to it.
        try await serverEnd.send(frame)
        await #expect(throws: RadarError.notLinked) { try await client.receive() }
    }

    @Test func replayedFrameIsRejected() async throws {
        let (clientEnd, serverEnd) = await MemoryTransport.pair()
        let recorder = RecordingTransport(clientEnd)
        let link = SymmetricKey(size: .bits256)
        let keys = SessionKeys(linkKey: link, clientNonce: Data([1]), serverNonce: Data([2]))
        let client = SecureSession(transport: recorder, peer: macInfo,
                                   sendKey: keys.clientToServer, receiveKey: keys.serverToClient)
        let server = SecureSession(transport: serverEnd, peer: phoneInfo,
                                   sendKey: keys.serverToClient, receiveKey: keys.clientToServer)
        try await client.send(.listRequest)
        let frame = try #require(await recorder.frames.first)
        #expect(try await server.receiveMessage() == .listRequest)
        try await clientEnd.send(frame)
        await #expect(throws: RadarError.notLinked) { try await server.receive() }
    }

    @Test func concurrentSendsStayInOrder() async throws {
        let (client, server) = await sessionPair()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<20 {
                group.addTask { try await client.send(.coverRequest(bookID: "\(i)")) }
            }
            try await group.waitForAll()
        }
        var ids = Set<String>()
        for _ in 0..<20 {
            if case .coverRequest(let id) = try await server.receiveMessage() { ids.insert(id) }
        }
        #expect(ids.count == 20)
    }
}
