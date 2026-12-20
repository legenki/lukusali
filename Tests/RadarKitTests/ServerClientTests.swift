import Foundation
import Testing
@testable import RadarKit

struct StubLibrary: RadarLibraryProvider {
    var entries: [RemoteBook] = []
    var covers: [String: Data] = [:]
    var files: [String: URL] = [:]
    func books() async -> [RemoteBook] { entries }
    func cover(bookID: String) async -> Data? { covers[bookID] }
    func fileURL(bookID: String) async -> URL? { files[bookID] }
    func contentHash(bookID: String) async -> String? { nil }
}

struct ServerClientTests {
    let folder: URL = {
        let url = FileManager.default.temporaryDirectory.appending(path: "radar-tests-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    func makeFile(size: Int) throws -> URL {
        var generator = SystemRandomNumberGenerator()
        let data = Data((0..<size).map { _ in UInt8.random(in: 0...255, using: &generator) })
        let url = folder.appending(path: "\(UUID().uuidString).epub")
        try data.write(to: url)
        return url
    }

    func serving(_ library: StubLibrary) async -> SecureSession {
        let (client, server) = await sessionPair()
        Task { await RadarServer.serve(server, provider: library) }
        return client
    }

    @Test(.timeLimit(.minutes(1))) func listAndCover() async throws {
        defer { cleanUp() }
        let book = RemoteBook(id: "b1", title: "Emma", author: "Jane Austen", format: "epub", fileName: "Emma.epub",
                              fileSize: 10, progress: 0.5, locatorJSON: nil, contentHash: "aa")
        let client = await serving(StubLibrary(entries: [book], covers: ["b1": Data([9, 9])]))
        #expect(try await RadarClient.list(client) == [book])
        #expect(try await RadarClient.cover(client, bookID: "b1") == Data([9, 9]))
        #expect(try await RadarClient.cover(client, bookID: "nope") == nil)
        await client.close()
    }

    @Test(.timeLimit(.minutes(1))) func downloadArrivesWhole() async throws {
        defer { cleanUp() }
        let source = try makeFile(size: 600_000)
        let client = await serving(StubLibrary(files: ["b1": source]))
        let target = folder.appending(path: "b1.part")
        let progress = Counter()
        let reported = try await RadarClient.download(client, bookID: "b1", to: target) { _ in
            Task { await progress.increment() }
        }
        #expect(try Data(contentsOf: target) == Data(contentsOf: source))
        #expect(reported == (try FileHasher.sha256(of: source)))
        #expect(try FileHasher.sha256(of: target) == reported)
        await client.close()
    }

    @Test(.timeLimit(.minutes(1))) func downloadResumesFromThePartialFile() async throws {
        defer { cleanUp() }
        let source = try makeFile(size: 300_000)
        let target = folder.appending(path: "b1.part")
        try Data(contentsOf: source).prefix(100_000).write(to: target)
        let client = await serving(StubLibrary(files: ["b1": source]))
        _ = try await RadarClient.download(client, bookID: "b1", to: target) { _ in }
        #expect(try Data(contentsOf: target) == Data(contentsOf: source))
        await client.close()
    }

    @Test(.timeLimit(.minutes(1))) func missingBookIsReported() async throws {
        defer { cleanUp() }
        let client = await serving(StubLibrary())
        await #expect(throws: RadarError.peer(.notFound, "")) {
            try await RadarClient.download(client, bookID: "gone", to: folder.appending(path: "gone.part")) { _ in }
        }
        await client.close()
    }

    @Test(.timeLimit(.minutes(1))) func hashOfAKnownFile() throws {
        defer { cleanUp() }
        let url = folder.appending(path: "abc.txt")
        try Data("abc".utf8).write(to: url)
        #expect(try FileHasher.sha256(of: url) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}
