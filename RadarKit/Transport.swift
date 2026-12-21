import Foundation
import os

/// Moves whole frames between two devices.
public protocol FrameTransport: AnyObject, Sendable {
    func send(_ frame: Data) async throws
    /// Receives one frame; a frame longer than `maxFrame` throws `RadarError.protocolViolation`.
    func receive(maxFrame: Int) async throws -> Data
    func close() async
}

extension FrameTransport {
    /// Sends an unencrypted message (linking and greeting only).
    public func send(_ message: RadarMessage) async throws {
        try await send(RadarRecord.message(message).encoded())
    }

    /// Receives a frame of a sealed session, up to `RadarProtocol.maxFrame`.
    public func receive() async throws -> Data {
        try await receive(maxFrame: RadarProtocol.maxFrame)
    }

    /// Receives an unencrypted message (first message, greeting, linking), up to `RadarProtocol.maxPlainFrame`.
    public func receiveMessage(maxFrame: Int = RadarProtocol.maxPlainFrame) async throws -> RadarMessage {
        guard case .message(let message) = try RadarRecord(decoding: try await receive(maxFrame: maxFrame)) else {
            throw RadarError.protocolViolation
        }
        return message
    }
}

/// Two connected ends in memory, for tests.
public actor MemoryTransport: FrameTransport {
    private var peer: MemoryTransport?
    private var inbox: [Data] = []
    private var waiters: [CheckedContinuation<Data, Error>] = []
    private var closed = false

    public static func pair() async -> (MemoryTransport, MemoryTransport) {
        let a = MemoryTransport()
        let b = MemoryTransport()
        await a.connect(to: b)
        await b.connect(to: a)
        return (a, b)
    }

    private func connect(to other: MemoryTransport) { peer = other }

    private func deliver(_ frame: Data) {
        if !waiters.isEmpty {
            waiters.removeFirst().resume(returning: frame)
        } else {
            inbox.append(frame)
        }
    }

    private func peerClosed() {
        closed = true
        failWaiters()
    }

    private func failWaiters() {
        let pending = waiters
        waiters = []
        for waiter in pending { waiter.resume(throwing: RadarError.closed) }
    }

    public func send(_ frame: Data) async throws {
        guard !closed, let peer else { throw RadarError.closed }
        await peer.deliver(frame)
    }

    public func receive(maxFrame: Int) async throws -> Data {
        let frame: Data
        if !inbox.isEmpty {
            frame = inbox.removeFirst()
        } else {
            if closed { throw RadarError.closed }
            frame = try await withCheckedThrowingContinuation { waiters.append($0) }
        }
        guard frame.count <= maxFrame else { throw RadarError.protocolViolation }
        return frame
    }

    public func close() async {
        guard !closed else { return }
        closed = true
        failWaiters()
        await peer?.peerClosed()
    }
}

/// Lets exactly one of several callbacks resume a continuation.
public final class OnceFlag: Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: false)
    public init() {}
    public func claim() -> Bool {
        lock.withLock { claimed in
            if claimed { return false }
            claimed = true
            return true
        }
    }
}

/// Runs callers one at a time, in arrival order.
public actor SerialGate {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init() {}

    public func enter() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    public func leave() {
        if waiters.isEmpty {
            busy = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}
