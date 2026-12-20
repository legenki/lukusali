import CryptoKit
import Foundation
@testable import RadarKit

let macInfo = DeviceInfo(id: "mac", name: "MacBook")
let phoneInfo = DeviceInfo(id: "phone", name: "iPhone")

/// Two ends of an encrypted session over memory. `serverLinkKey` lets a test give the server a different key.
func sessionPair(serverLinkKey: SymmetricKey? = nil) async -> (client: SecureSession, server: SecureSession) {
    let (clientEnd, serverEnd) = await MemoryTransport.pair()
    let link = SymmetricKey(size: .bits256)
    let clientNonce = Pairing.randomNonce()
    let serverNonce = Pairing.randomNonce()
    let clientKeys = SessionKeys(linkKey: link, clientNonce: clientNonce, serverNonce: serverNonce)
    let serverKeys = SessionKeys(linkKey: serverLinkKey ?? link, clientNonce: clientNonce, serverNonce: serverNonce)
    let client = SecureSession(transport: clientEnd, peer: macInfo,
                               sendKey: clientKeys.clientToServer, receiveKey: clientKeys.serverToClient)
    let server = SecureSession(transport: serverEnd, peer: phoneInfo,
                               sendKey: serverKeys.serverToClient, receiveKey: serverKeys.clientToServer)
    return (client, server)
}

func capture<T: Sendable>(_ body: () async throws -> T) async -> Result<T, Error> {
    do { return .success(try await body()) } catch { return .failure(error) }
}

extension Result {
    var error: Failure? { if case .failure(let e) = self { e } else { nil } }
}

/// Holds the code a host shows, for the joiner side of a test to read.
actor CodeBox {
    private var code: String?
    private var waiters: [CheckedContinuation<String, Never>] = []

    func set(_ value: String) {
        code = value
        for waiter in waiters { waiter.resume(returning: value) }
        waiters = []
    }

    func wait() async -> String {
        if let code { return code }
        return await withCheckedContinuation { waiters.append($0) }
    }
}

actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}
