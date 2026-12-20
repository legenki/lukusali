import CryptoKit
import Foundation

/// An encrypted, authenticated channel to a linked device.
/// Send one request at a time: frames carry a counter, so overlapping sends from two tasks would arrive out of order.
public actor SecureSession {
    public let peer: DeviceInfo
    private let transport: any FrameTransport
    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey
    private var sendCounter: UInt64 = 0
    private var receiveCounter: UInt64 = 0

    public init(transport: any FrameTransport, peer: DeviceInfo, sendKey: SymmetricKey, receiveKey: SymmetricKey) {
        self.transport = transport
        self.peer = peer
        self.sendKey = sendKey
        self.receiveKey = receiveKey
    }

    private static func nonce(_ counter: UInt64) -> ChaChaPoly.Nonce {
        var bytes = Data(count: 4)
        withUnsafeBytes(of: counter.bigEndian) { bytes.append(contentsOf: $0) }
        return try! ChaChaPoly.Nonce(data: bytes)
    }

    public func send(_ record: RadarRecord) async throws {
        let box = try ChaChaPoly.seal(try record.encoded(), using: sendKey, nonce: Self.nonce(sendCounter))
        sendCounter += 1
        try await transport.send(box.ciphertext + box.tag)
    }

    public func send(_ message: RadarMessage) async throws {
        try await send(.message(message))
    }

    public func receive() async throws -> RadarRecord {
        let frame = try await transport.receive()
        guard frame.count >= 16 else { throw RadarError.notLinked }
        let plain: Data
        do {
            let box = try ChaChaPoly.SealedBox(nonce: Self.nonce(receiveCounter),
                                               ciphertext: frame.dropLast(16), tag: frame.suffix(16))
            plain = try ChaChaPoly.open(box, using: receiveKey)
        } catch {
            throw RadarError.notLinked
        }
        receiveCounter += 1
        return try RadarRecord(decoding: plain)
    }

    public func receiveMessage() async throws -> RadarMessage {
        guard case .message(let message) = try await receive() else { throw RadarError.protocolViolation }
        return message
    }

    public func close() async {
        await transport.close()
    }
}
