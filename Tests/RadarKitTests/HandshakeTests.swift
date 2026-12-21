import CryptoKit
import Foundation
import Testing
@testable import RadarKit

struct HandshakeTests {
    /// The phone connects to the Mac. `macKnows` is what the Mac has stored for the phone.
    func connect(macKnows: LinkedDevice?, phoneKnows: LinkedDevice) async
        -> (client: Result<SecureSession, Error>, server: Result<SecureSession, Error>) {
        let (phoneEnd, macEnd) = await MemoryTransport.pair()
        async let server = capture {
            guard case .hello(let client, let nonce) = try await macEnd.receiveMessage() else { throw RadarError.protocolViolation }
            return try await Handshake.accept(over: macEnd, me: macInfo, client: client, clientNonce: nonce) { id in
                macKnows?.id == id ? macKnows : nil
            }
        }
        async let client = capture { try await Handshake.connect(over: phoneEnd, me: phoneInfo, link: phoneKnows) }
        return await (client, server)
    }

    @Test(.timeLimit(.minutes(1))) func linkedDevicesTalk() async throws {
        let key = SymmetricKey(size: .bits256)
        let result = await connect(macKnows: LinkedDevice(id: "phone", name: "iPhone", key: key),
                                   phoneKnows: LinkedDevice(id: "mac", name: "MacBook", key: key))
        let client = try result.client.get()
        let server = try result.server.get()
        #expect(await client.peer == macInfo)
        #expect(await server.peer == phoneInfo)
        try await client.send(.listRequest)
        #expect(try await server.receiveMessage() == .listRequest)
        try await server.send(.list(books: []))
        #expect(try await client.receiveMessage() == .list(books: []))
    }

    @Test(.timeLimit(.minutes(1))) func deviceThatIsNotLinkedIsRefused() async {
        let result = await connect(macKnows: nil,
                                   phoneKnows: LinkedDevice(id: "mac", name: "MacBook", key: SymmetricKey(size: .bits256)))
        #expect(result.server.error as? RadarError == .unknownPeer)
        // The Mac says why before hanging up, so the phone can tell the person to link again.
        #expect(result.client.error as? RadarError == .notLinked)
    }

    @Test(.timeLimit(.minutes(1))) func deviceWithTheWrongKeyCannotRead() async throws {
        let result = await connect(macKnows: LinkedDevice(id: "phone", name: "iPhone", key: SymmetricKey(size: .bits256)),
                                   phoneKnows: LinkedDevice(id: "mac", name: "MacBook", key: SymmetricKey(size: .bits256)))
        let client = try result.client.get()
        let server = try result.server.get()
        try await client.send(.listRequest)
        await #expect(throws: RadarError.notLinked) { try await server.receive() }
    }

    @Test(.timeLimit(.minutes(1))) func answerFromAnotherDeviceIsRefused() async {
        let key = SymmetricKey(size: .bits256)
        let result = await connect(macKnows: LinkedDevice(id: "phone", name: "iPhone", key: key),
                                   phoneKnows: LinkedDevice(id: "ipad", name: "iPad", key: key))
        #expect(result.client.error as? RadarError == .unknownPeer)
    }
}
