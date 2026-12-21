import Foundation
import RadarKit
import SwiftData

/// Serves this device's library to linked devices.
/// `nonisolated`: with approachable concurrency a main-actor class would get a main-actor conformance,
/// which cannot be used as a `Sendable` provider from RadarKit.
nonisolated final class LibraryRadarProvider: RadarLibraryProvider {
    nonisolated func books() async -> [RemoteBook] {
        await MainActor.run { LibraryStore.shared.radarBooks() }
    }

    nonisolated func cover(bookID: String) async -> Data? {
        await MainActor.run { LibraryStore.shared.radarBook(id: bookID)?.coverData }
    }

    nonisolated func fileURL(bookID: String) async -> URL? {
        await MainActor.run {
            LibraryStore.shared.radarBook(id: bookID).flatMap { LibraryStore.shared.url(for: $0) }
        }
    }

    nonisolated func contentHash(bookID: String) async -> String? {
        await MainActor.run { LibraryStore.shared.radarBook(id: bookID)?.contentHash }
    }
}

extension LibraryStore {
    func radarBooks() -> [RemoteBook] {
        let books = (try? context.fetch(FetchDescriptor<Book>())) ?? []
        return books.sorted(by: LibraryShelf.openedFirst).compactMap { book in
            guard let url = url(for: book), FileManager.default.fileExists(atPath: url.path) else { return nil }
            return RemoteBook(book: book)
        }
    }

    func radarBook(id: String) -> Book? {
        UUID(uuidString: id).flatMap { book(uid: $0) }
    }

    /// True while `indexContentHashes()` runs, so that only one pass runs at a time (macOS has a task per window).
    private static var isIndexingContentHashes = false

    /// Fills in `contentHash` for books added before Book Radar existed. Call it only when the radar is in use:
    /// it reads every such book in full. Files that are not on this device (iCloud items not downloaded) are
    /// skipped and never downloaded; the server hashes those on demand.
    func indexContentHashes() async {
        guard !Self.isIndexingContentHashes else { return }
        Self.isIndexingContentHashes = true
        defer { Self.isIndexingContentHashes = false }
        let missing = FetchDescriptor<Book>(predicate: #Predicate { $0.contentHash == nil })
        guard let books = try? context.fetch(missing), !books.isEmpty else { return }
        let pending: [(uid: UUID, url: URL)] = books.compactMap { book in
            guard let url = url(for: book), FileManager.default.fileExists(atPath: url.path) else { return nil }
            return (book.uid, url)
        }
        for (index, item) in pending.enumerated() {
            let url = item.url
            let hash = await Task.detached(priority: .utility) { () -> String? in
                guard Self.isLocal(url) else { return nil }
                return try? FileHasher.sha256(of: url)
            }.value
            // The book may have been deleted or updated while hashing.
            if let hash, let book = book(uid: item.uid), book.contentHash == nil { book.contentHash = hash }
            if index % 20 == 19 { try? context.save() }
        }
        try? context.save()
    }

    /// False for an iCloud item whose current version is not downloaded: reading it would download it.
    nonisolated private static func isLocal(_ url: URL) -> Bool {
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        guard let values = try? url.resourceValues(forKeys: keys), values.isUbiquitousItem == true else { return true }
        return values.ubiquitousItemDownloadingStatus == .current
    }
}

extension RemoteBook {
    init(book: Book) {
        self.init(id: book.uid.uuidString, title: book.title, author: book.author, format: book.formatRaw,
                  fileName: book.fileName, fileSize: book.fileSize, progress: book.progress,
                  locatorJSON: book.locatorJSON, contentHash: book.contentHash)
    }
}
