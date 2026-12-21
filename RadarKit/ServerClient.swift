import CryptoKit
import Foundation

/// What a device shares with its linked devices.
public protocol RadarLibraryProvider: Sendable {
    func books() async -> [RemoteBook]
    func cover(bookID: String) async -> Data?
    func fileURL(bookID: String) async -> URL?
    func contentHash(bookID: String) async -> String?
}

public enum FileHasher {
    public static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

public enum RadarServer {
    /// Answers requests until the other device hangs up. Runs off the caller's actor: it reads files.
    /// With `firstRequestTimeout`, the session is closed unless a valid sealed request arrives in time,
    /// so a device that only claims a linked ID cannot hold the connection open.
    @concurrent
    public static func serve(_ session: SecureSession, provider: any RadarLibraryProvider,
                             firstRequestTimeout: Duration? = nil) async {
        let watchdog: Task<Void, Never>? = firstRequestTimeout.map { timeout in
            Task {
                do { try await Task.sleep(for: timeout) } catch { return }
                await session.close()
            }
        }
        defer { watchdog?.cancel() }
        do {
            while true {
                let request = try await session.receiveMessage()
                watchdog?.cancel()
                switch request {
                case .listRequest:
                    try await session.send(.list(books: await provider.books()))
                case .coverRequest(let id):
                    try await session.send(.cover(bookID: id, data: await provider.cover(bookID: id)))
                case .fileRequest(let id, let offset):
                    try await sendFile(id, from: offset, over: session, provider: provider)
                default:
                    try await session.send(.error(code: .badRequest, message: ""))
                }
            }
        } catch {
            await session.close()
        }
    }

    private static func sendFile(_ id: String, from offset: Int64, over session: SecureSession,
                                 provider: any RadarLibraryProvider) async throws {
        guard let url = await provider.fileURL(bookID: id), let handle = try? FileHandle(forReadingFrom: url) else {
            try await session.send(.error(code: .notFound, message: ""))
            return
        }
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        guard offset >= 0, UInt64(offset) <= size else {
            try await session.send(.error(code: .badRequest, message: ""))
            return
        }
        let hash: String
        if let known = await provider.contentHash(bookID: id) {
            hash = known
        } else {
            hash = try FileHasher.sha256(of: url)
        }
        try handle.seek(toOffset: UInt64(offset))
        while let chunk = try handle.read(upToCount: RadarProtocol.chunkSize), !chunk.isEmpty {
            try await session.send(.chunk(chunk))
        }
        try await session.send(.fileEnd(bookID: id, sha256: hash))
    }
}

public enum RadarClient {
    public static func list(_ session: SecureSession) async throws -> [RemoteBook] {
        try await session.send(.listRequest)
        switch try await session.receiveMessage() {
        case .list(let books): return books
        case .error(let code, let message): throw RadarError.peer(code, message)
        default: throw RadarError.protocolViolation
        }
    }

    public static func cover(_ session: SecureSession, bookID: String) async throws -> Data? {
        try await session.send(.coverRequest(bookID: bookID))
        switch try await session.receiveMessage() {
        case .cover(let id, let data) where id == bookID: return data
        case .error(let code, let message): throw RadarError.peer(code, message)
        default: throw RadarError.protocolViolation
        }
    }

    /// Appends the rest of a book to `partial`, starting at its current size; a partial larger than
    /// `expectedSize` is discarded first. Returns the SHA-256 the sender reported for the whole file;
    /// checking it is the caller's job. After any thrown error the session is mid-stream: the caller must close it.
    /// Runs off the caller's actor: it writes the file.
    @concurrent
    public static func download(_ session: SecureSession, bookID: String, expectedSize: Int64, to partial: URL,
                                progress: @Sendable (Int64) -> Void) async throws -> String {
        let fm = FileManager.default
        if !fm.fileExists(atPath: partial.path) {
            fm.createFile(atPath: partial.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: partial)
        defer { try? handle.close() }
        var written = Int64(try handle.seekToEnd())
        if written > expectedSize {
            try handle.truncate(atOffset: 0)
            written = 0
        }
        try await session.send(.fileRequest(bookID: bookID, offset: written))
        while true {
            switch try await session.receive() {
            case .chunk(let data):
                guard written + Int64(data.count) <= expectedSize else { throw RadarError.protocolViolation }
                try handle.write(contentsOf: data)
                written += Int64(data.count)
                progress(written)
            case .message(.fileEnd(let id, let sha256)):
                guard id == bookID, written == expectedSize else { throw RadarError.protocolViolation }
                try handle.synchronize()
                return sha256
            case .message(.error(let code, let message)):
                throw RadarError.peer(code, message)
            default:
                throw RadarError.protocolViolation
            }
        }
    }
}
