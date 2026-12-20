import Foundation
import Network

/// Length-prefixed frames over a Network.framework connection.
public final class NWTransport: FrameTransport, @unchecked Sendable {
    public let connection: NWConnection
    private let queue = DispatchQueue(label: "app.lukusali.radar.connection")

    public init(_ connection: NWConnection) {
        self.connection = connection
    }

    /// Starts the connection and waits until it is ready.
    public func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = OnceFlag()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.claim() { continuation.resume() }
                case .failed(let error), .waiting(let error):
                    if once.claim() { continuation.resume(throwing: error) }
                case .cancelled:
                    if once.claim() { continuation.resume(throwing: RadarError.closed) }
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }

    public func send(_ frame: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: FrameCodec.prefixed(frame), completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    public func receive() async throws -> Data {
        let length = try FrameCodec.length(ofHeader: try await read(4))
        return length == 0 ? Data() : try await read(length)
    }

    private func read(_ count: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, data.count == count {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: RadarError.closed)
                }
            }
        }
    }

    public func close() async {
        connection.cancel()
    }
}
