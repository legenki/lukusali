import Foundation
import Network

/// Length-prefixed frames over a Network.framework connection.
public final class NWTransport: FrameTransport, Sendable {
    public let connection: NWConnection
    private let queue = DispatchQueue(label: "app.lukusali.radar.connection")

    public init(_ connection: NWConnection) {
        self.connection = connection
    }

    /// Starts the connection and waits until it is ready.
    ///
    /// `.waiting` is not fatal: peer-to-peer links sit there briefly while Network.framework
    /// retries. If the connection is not ready within `timeout`, it is cancelled and
    /// `RadarError.closed` is thrown.
    public func start(timeout: Duration = .seconds(10)) async throws {
        let connection = self.connection
        let queue = self.queue
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let once = OnceFlag()
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        if once.claim() { continuation.resume() }
                    case .failed(let error):
                        connection.cancel()
                        if once.claim() { continuation.resume(throwing: error) }
                    case .cancelled:
                        if once.claim() { continuation.resume(throwing: RadarError.closed) }
                    default:
                        break
                    }
                }
                let (seconds, attoseconds) = timeout.components
                let delay = Double(seconds) + Double(attoseconds) / 1e18
                queue.asyncAfter(deadline: .now() + delay) {
                    if once.claim() {
                        connection.cancel()
                        continuation.resume(throwing: RadarError.closed)
                    }
                }
                connection.start(queue: queue)
            }
        } onCancel: {
            connection.cancel()
        }
    }

    public func send(_ frame: Data) async throws {
        let connection = self.connection
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                connection.send(content: FrameCodec.prefixed(frame), completion: .contentProcessed { error in
                    if error != nil { continuation.resume(throwing: RadarError.closed) } else { continuation.resume() }
                })
            }
        } onCancel: {
            connection.cancel()
        }
    }

    /// Receives one frame: a header read followed by a body read.
    /// One receiver at a time: concurrent calls would interleave the two reads and corrupt framing.
    /// A frame longer than `maxFrame` is refused before its body is read, and the connection is cancelled.
    public func receive(maxFrame: Int) async throws -> Data {
        let length: Int
        do {
            length = try FrameCodec.length(ofHeader: try await read(4), maxFrame: maxFrame)
        } catch RadarError.protocolViolation {
            connection.cancel()
            throw RadarError.protocolViolation
        }
        return length == 0 ? Data() : try await read(length)
    }

    private func read(_ count: Int) async throws -> Data {
        let connection = self.connection
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                    if error == nil, let data, data.count == count {
                        continuation.resume(returning: data)
                    } else {
                        continuation.resume(throwing: RadarError.closed)
                    }
                }
            }
        } onCancel: {
            connection.cancel()
        }
    }

    public func close() async {
        connection.cancel()
    }
}
