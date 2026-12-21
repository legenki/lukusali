import CryptoKit
import Foundation

/// An encrypted, authenticated channel to a linked device.
/// Frames carry a counter, so sealing and sending (and receiving) run one at a time, in arrival order.
public actor SecureSession {
    public let peer: DeviceInfo
    private let transport: any FrameTransport
    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey
    private var sendCounter: UInt64 = 0
    private var receiveCounter: UInt64 = 0
    private let sendGate = SerialGate()
    private let receiveGate = SerialGate()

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
        let plain = try record.encoded()
        await sendGate.enter()
        do {
            let box = try ChaChaPoly.seal(plain, using: sendKey, nonce: Self.nonce(sendCounter))
            sendCounter += 1
            try await transport.send(box.ciphertext + box.tag)
        } catch {
            await sendGate.leave()
            throw error
        }
        await sendGate.leave()
    }

    public func send(_ message: RadarMessage) async throws {
        try await send(.message(message))
    }

    public func receive() async throws -> RadarRecord {
        await receiveGate.enter()
        let plain: Data
        do {
            plain = try await openNextFrame()
        } catch {
            await receiveGate.leave()
            throw error
        }
        await receiveGate.leave()
        return try RadarRecord(decoding: plain)
    }

    private func openNextFrame() async throws -> Data {
        let frame = try await transport.receive(maxFrame: RadarProtocol.maxFrame)
        do {
            guard frame.count >= 16 else { throw RadarError.notLinked }
            let box = try ChaChaPoly.SealedBox(nonce: Self.nonce(receiveCounter),
                                               ciphertext: frame.dropLast(16), tag: frame.suffix(16))
            let plain = try ChaChaPoly.open(box, using: receiveKey)
            receiveCounter += 1
            return plain
        } catch {
            await transport.close()
            throw RadarError.notLinked
        }
    }

    public func receiveMessage() async throws -> RadarMessage {
        guard case .message(let message) = try await receive() else { throw RadarError.protocolViolation }
        return message
    }

    public func close() async {
        await transport.close()
    }
}
