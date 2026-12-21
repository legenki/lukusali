import CryptoKit
import Foundation
import Network
import Testing
@testable import RadarKit

struct NWTransportTests {
    @Test(.timeLimit(.minutes(1))) func linkedDevicesTransferABookOverLoopback() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "radar-nw-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = folder.appending(path: "book.epub")
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data((0..<400_000).map { UInt8($0 % 251) }).write(to: source)
        let book = RemoteBook(id: "b1", title: "Book", author: "", format: "epub", fileName: "book.epub",
                              fileSize: 400_000, progress: 0, locatorJSON: nil, contentHash: nil)
        let library = StubLibrary(entries: [book], files: ["b1": source])
        let key = SymmetricKey(size: .bits256)
        let macKnows = LinkedDevice(id: "phone", name: "iPhone", key: key)

        let listener = try NWListener(using: .tcp, on: .any)
        let (connections, newConnection) = AsyncStream<NWConnection>.makeStream()
        listener.newConnectionHandler = { newConnection.yield($0) }
        let port: NWEndpoint.Port = try await withCheckedThrowingContinuation { continuation in
            let once = OnceFlag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: if once.claim() { continuation.resume(returning: listener.port!) }
                case .failed(let error): if once.claim() { continuation.resume(throwing: error) }
                default: break
                }
            }
            listener.start(queue: .global())
        }
        defer { listener.cancel() }

        @Sendable func serveOnce() async throws {
            var iterator = connections.makeAsyncIterator()
            guard let connection = await iterator.next() else { return }
            let transport = NWTransport(connection)
            try await transport.start()
            guard case .hello(let client, let nonce) = try await transport.receiveMessage() else {
                await transport.close()
                return
            }
            let session = try await Handshake.accept(over: transport, me: macInfo, client: client, clientNonce: nonce) { _ in macKnows }
            await RadarServer.serve(session, provider: library)
        }
        async let served: Void = serveOnce()

        let transport = NWTransport(NWConnection(host: "127.0.0.1", port: port, using: .tcp))
        defer { Task { await transport.close() } }
        try await transport.start()
        let session = try await Handshake.connect(over: transport, me: phoneInfo,
                                                  link: LinkedDevice(id: "mac", name: "MacBook", key: key))
        #expect(try await RadarClient.list(session) == [book])
        let target = folder.appending(path: "b1.part")
        let reported = try await RadarClient.download(session, bookID: "b1", expectedSize: 400_000, to: target) { _ in }
        #expect(try FileHasher.sha256(of: target) == reported)
        #expect(try Data(contentsOf: target) == Data(contentsOf: source))
        await session.close()
        try await served
    }

    @Test(.timeLimit(.minutes(1))) func oversizedFirstMessageIsRefusedBeforeItsBodyArrives() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let (connections, newConnection) = AsyncStream<NWConnection>.makeStream()
        listener.newConnectionHandler = { newConnection.yield($0) }
        let port: NWEndpoint.Port = try await withCheckedThrowingContinuation { continuation in
            let once = OnceFlag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: if once.claim() { continuation.resume(returning: listener.port!) }
                case .failed(let error): if once.claim() { continuation.resume(throwing: error) }
                default: break
                }
            }
            listener.start(queue: .global())
        }
        defer { listener.cancel() }

        let client = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
        let sender = NWTransport(client)
        defer { Task { await sender.close() } }
        try await sender.start()
        // Only a header that announces 1 MiB; the body never comes, so a reader that waited for it would hang.
        let header = FrameCodec.prefixed(Data(count: 1 << 20)).prefix(4)
        client.send(content: header, completion: .idempotent)

        var iterator = connections.makeAsyncIterator()
        let connection = try #require(await iterator.next())
        let transport = NWTransport(connection)
        try await transport.start()
        await #expect(throws: RadarError.protocolViolation) { try await transport.receiveMessage() }
    }

    @Test(.timeLimit(.minutes(1))) func startTimesOutWhenNobodyListens() async throws {
        // Find a free port: bind to port 0, read it back, close the socket.
        let port = try Self.freeLoopbackPort()

        let transport = NWTransport(NWConnection(host: "127.0.0.1", port: port, using: .tcp))
        defer { Task { await transport.close() } }
        do {
            try await transport.start(timeout: .seconds(2))
            Issue.record("start() should not succeed with nobody listening")
        } catch {
            // Either RadarError.closed (timeout) or an NWError from .failed.
        }
    }

    private static func freeLoopbackPort() throws -> NWEndpoint.Port {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else { throw POSIXError(.EADDRINUSE) }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        guard named == 0, let port = NWEndpoint.Port(rawValue: UInt16(bigEndian: address.sin_port)) else { throw POSIXError(.EIO) }
        return port
    }
}
