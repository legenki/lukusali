import Foundation
import RadarKit
import SwiftData

/// Downloads books from linked devices: pauses when a device goes away, resumes when it is back,
/// checks the hash and adds the book to the library.
@Observable
final class RadarDownloads {
    static let shared = RadarDownloads()

    enum State: Equatable {
        case downloading(Double)
        case paused
        case failed(String)
    }

    private struct Item {
        let book: RemoteBook
        let peerID: String
        let peerName: String
    }

    private(set) var states: [String: State] = [:]
    @ObservationIgnored private var items: [String: Item] = [:]
    @ObservationIgnored private var running: Set<String> = []

    static var partialFolder: URL { URL.cachesDirectory.appending(path: "Radar") }

    func download(_ book: RemoteBook, from peerID: String, peerName: String) {
        items[book.id] = Item(book: book, peerID: peerID, peerName: peerName)
        start(book.id)
    }

    func retry(_ id: String) {
        start(id)
    }

    func peersChanged(nearbyIDs: Set<String>) {
        for (id, item) in items where states[id] == .paused && nearbyIDs.contains(item.peerID) {
            start(id)
        }
    }

    private func start(_ id: String) {
        guard let item = items[id], !running.contains(id) else { return }
        running.insert(id)
        states[id] = .downloading(0)
        Task {
            await run(item)
            running.remove(id)
        }
    }

    private func run(_ item: Item) async {
        let fm = FileManager.default
        let book = item.book
        try? fm.createDirectory(at: Self.partialFolder, withIntermediateDirectories: true)
        let partial = Self.partialFolder.appending(path: "\(item.peerID)-\(book.id).part")
        let total = Double(max(book.fileSize, 1))
        do {
            let session = try await PeerService.shared.openSession(to: item.peerID)
            let expected: String
            do {
                expected = try await RadarClient.download(session, bookID: book.id, expectedSize: book.fileSize, to: partial) { written in
                    Task { @MainActor in
                        if case .downloading? = self.states[book.id] {
                            self.states[book.id] = .downloading(min(Double(written) / total, 1))
                        }
                    }
                }
            } catch {
                await session.close()
                throw error
            }
            await session.close()
            let actual = try await Task.detached(priority: .utility) { try FileHasher.sha256(of: partial) }.value
            guard actual == expected else { throw RadarError.hashMismatch }

            let folder = fm.temporaryDirectory.appending(path: UUID().uuidString)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: folder) }
            let file = folder.appending(path: Self.safeFileName(book.fileName))
            try fm.moveItem(at: partial, to: file)
            let imported = await LibraryStore.shared.importFiles([file])
            if let local = imported.first {
                local.contentHash = actual
                if local.progress == 0 {
                    local.progress = book.progress
                    local.locatorJSON = book.locatorJSON
                }
                try? LibraryStore.shared.context.save()
            }
            items[book.id] = nil
            states[book.id] = nil
        } catch {
            let state = Self.state(for: error, peerName: item.peerName)
            states[book.id] = state
            if case .failed = state {
                items[book.id] = nil
                try? fm.removeItem(at: partial)
            }
        }
    }

    /// A lost connection pauses; everything else fails with a message.
    private static func state(for error: Error, peerName: String) -> State {
        let nsError = error as NSError
        if (nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteOutOfSpaceError)
            || (nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOSPC)) {
            return .failed(String(localized: "Not enough free space for this book."))
        }
        switch error {
        case RadarError.peer(.notFound, _):
            return .failed(String(localized: "This book is no longer on \(peerName)."))
        case RadarError.hashMismatch, RadarError.protocolViolation, RadarError.peer(.badRequest, _):
            return .failed(String(localized: "The book arrived damaged. Try again."))
        default:
            return .paused
        }
    }

    private static func safeFileName(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return cleaned.isEmpty ? "Book" : cleaned
    }
}
