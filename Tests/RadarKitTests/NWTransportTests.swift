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
            guard case .hello(let client, let nonce) = try await transport.receiveMessage() else { return }
            let session = try await Handshake.accept(over: transport, me: macInfo, client: client, clientNonce: nonce) { _ in macKnows }
            await RadarServer.serve(session, provider: library)
        }
        async let served: Void = serveOnce()

        let transport = NWTransport(NWConnection(host: "127.0.0.1", port: port, using: .tcp))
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
}
