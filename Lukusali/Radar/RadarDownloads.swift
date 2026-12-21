import Foundation
import Network
import RadarKit
import SwiftData
import Synchronization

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
        /// Order of arrival, so queued downloads start first come, first served.
        let sequence: Int
    }

    /// Downloads running at once from one device. Each opens its own session, and the other device serves only
    /// a few sessions per device; the rest wait, shown as paused, and start as running ones end.
    private static let maxRunningPerPeer = 2
    /// After a download pauses (lost connection, device busy), queued ones wait this long before trying.
    private static let retryAfterPause: Duration = .seconds(3)

    private(set) var states: [String: State] = [:]
    @ObservationIgnored private var items: [String: Item] = [:]
    @ObservationIgnored private var running: Set<String> = []
    @ObservationIgnored private var tokens: [String: UUID] = [:]
    @ObservationIgnored private var nextSequence = 0

    private enum LocalFailure: Error {
        case notAdded
        case noSpace(Int64)
    }

    /// Remembers the last whole percent sent, so progress hops to the main actor only when it changes.
    private nonisolated final class Throttle: Sendable {
        private let last = Mutex<Int>(-1)
        func changed(to percent: Int) -> Bool {
            last.withLock { value in
                if value == percent { return false }
                value = percent
                return true
            }
        }
    }

    static var partialFolder: URL { URL.cachesDirectory.appending(path: "Radar") }

    func download(_ book: RemoteBook, from peerID: String, peerName: String) {
        // Both IDs go into the partial file's path: anything but a UUID could point elsewhere.
        guard UUID(uuidString: book.id) != nil, UUID(uuidString: peerID) != nil else {
            items[book.id] = nil
            states[book.id] = .failed(String(localized: "This book cannot be downloaded from \(peerName)."))
            return
        }
        if let hash = book.contentHash, Self.libraryHas(hash: hash) {
            states[book.id] = nil
            items[book.id] = nil
            return
        }
        nextSequence += 1
        items[book.id] = Item(book: book, peerID: peerID, peerName: peerName, sequence: nextSequence)
        start(book.id)
    }

    func retry(_ id: String) {
        start(id)
    }

    /// Forgets a download that is not running, along with any partial file.
    func dismiss(_ id: String) {
        guard !running.contains(id) else { return }
        if let item = items.removeValue(forKey: id) {
            try? FileManager.default.removeItem(at: Self.partialFolder.appending(path: "\(item.peerID)-\(id).part"))
        }
        states[id] = nil
        tokens[id] = nil
    }

    func peersChanged(nearbyIDs: Set<String>) {
        for peerID in Set(items.values.map(\.peerID)) where nearbyIDs.contains(peerID) {
            startWaiting(for: peerID)
        }
    }

    private func runningCount(for peerID: String) -> Int {
        running.reduce(0) { $0 + (items[$1]?.peerID == peerID ? 1 : 0) }
    }

    /// Starts paused or queued downloads from `peerID`, oldest first, while slots are free.
    private func startWaiting(for peerID: String) {
        let waiting = items.values
            .filter { $0.peerID == peerID && states[$0.book.id] == .paused && !running.contains($0.book.id) }
            .sorted { $0.sequence < $1.sequence }
        for item in waiting where runningCount(for: peerID) < Self.maxRunningPerPeer {
            start(item.book.id)
        }
    }

    /// A download from `peerID` ended and freed a slot. After a pause the next one waits a moment, and only
    /// while the device is nearby, so a device that is gone or busy is not retried in a tight loop.
    private func slotFreed(for peerID: String, afterPause: Bool) {
        guard afterPause else {
            startWaiting(for: peerID)
            return
        }
        Task {
            try? await Task.sleep(for: Self.retryAfterPause)
            guard PeerService.shared.nearby.contains(where: { $0.id == peerID }) else { return }
            startWaiting(for: peerID)
        }
    }

    private static func libraryHas(hash: String) -> Bool {
        var descriptor = FetchDescriptor<Book>(predicate: #Predicate { $0.contentHash == hash })
        descriptor.fetchLimit = 1
        return ((try? LibraryStore.shared.context.fetchCount(descriptor)) ?? 0) > 0
    }

    private func start(_ id: String) {
        guard let item = items[id], !running.contains(id) else { return }
        // Over the limit for this device: queue it, shown as waiting.
        guard runningCount(for: item.peerID) < Self.maxRunningPerPeer else {
            states[id] = .paused
            return
        }
        running.insert(id)
        states[id] = .downloading(0)
        Task {
            await run(item)
            running.remove(id)
            slotFreed(for: item.peerID, afterPause: states[id] == .paused)
        }
    }

    private func run(_ item: Item) async {
        let fm = FileManager.default
        let book = item.book
        let token = UUID()
        tokens[book.id] = token
        try? fm.createDirectory(at: Self.partialFolder, withIntermediateDirectories: true)
        let partial = Self.partialFolder.appending(path: "\(item.peerID)-\(book.id).part")
        let total = Double(max(book.fileSize, 1))
        var shortfall: Int64?
        do {
            let partialSize = ((try? fm.attributesOfItem(atPath: partial.path))?[.size] as? NSNumber)?.int64Value ?? 0
            let needed = max(book.fileSize - partialSize, 0) + book.fileSize
            let values = try? URL.cachesDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            if let available = values?.volumeAvailableCapacityForImportantUsage, needed > available {
                shortfall = needed - available
                throw LocalFailure.noSpace(needed - available)
            }

            let session = try await PeerService.shared.openSession(to: item.peerID)
            let expected: String
            let throttle = Throttle()
            let id = book.id
            do {
                expected = try await RadarClient.download(session, bookID: id, expectedSize: book.fileSize, to: partial) { written in
                    let fraction = min(Double(written) / total, 1)
                    guard throttle.changed(to: Int(fraction * 100)) else { return }
                    Task { @MainActor in
                        guard self.tokens[id] == token, case .downloading? = self.states[id] else { return }
                        self.states[id] = .downloading(fraction)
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
            let file = folder.appending(path: Self.safeFileName(for: book))
            try fm.moveItem(at: partial, to: file)
            let imported = await LibraryStore.shared.importFiles([file])
            guard let local = imported.first else { throw LocalFailure.notAdded }
            local.contentHash = actual
            if local.progress == 0 {
                local.progress = book.progress
                local.locatorJSON = book.locatorJSON
            }
            try? LibraryStore.shared.context.save()
            items[book.id] = nil
            states[book.id] = nil
        } catch {
            guard tokens[book.id] == token else { return }
            let state = Self.state(for: error, peerName: item.peerName, bookSize: book.fileSize, shortfall: shortfall)
            states[book.id] = state
            if case .failed = state {
                try? fm.removeItem(at: partial)
            }
        }
    }

    private static func noSpaceMessage(_ bytes: Int64) -> String {
        let formatted = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        return String(localized: "Not enough free space. Free up \(formatted) and try again.")
    }

    /// A lost connection pauses; everything else fails with a message.
    private static func state(for error: Error, peerName: String, bookSize: Int64, shortfall: Int64?) -> State {
        if case LocalFailure.noSpace(let bytes) = error { return .failed(noSpaceMessage(bytes)) }
        if case LocalFailure.notAdded = error {
            return .failed(String(localized: "Lukusali could not add this book to the library."))
        }
        let nsError = error as NSError
        if (nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteOutOfSpaceError)
            || (nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOSPC)) {
            return .failed(noSpaceMessage(shortfall ?? bookSize))
        }
        if error is NWError || error is URLError { return .paused }
        if nsError.domain == NSPOSIXErrorDomain {
            let network: Set<Int32> = [ECONNRESET, ECONNREFUSED, ETIMEDOUT, ENETDOWN, ENETUNREACH, EHOSTUNREACH, EPIPE, ENOTCONN]
            if network.contains(Int32(nsError.code)) { return .paused }
        }
        switch error {
        case RadarError.closed, RadarError.cancelled, RadarError.peer(.busy, _), RadarError.peer(.failed, _):
            return .paused
        case RadarError.notLinked, RadarError.unknownPeer:
            return .failed(String(localized: "\(peerName) is no longer linked. Link it again in Devices."))
        case RadarError.peer(.notFound, _):
            return .failed(String(localized: "This book is no longer on \(peerName)."))
        case RadarError.hashMismatch, RadarError.protocolViolation, RadarError.peer(.badRequest, _):
            return .failed(String(localized: "The book arrived damaged. Try again."))
        default:
            return .failed(String(localized: "The book could not be saved. Try again."))
        }
    }

    private static func safeFileName(for book: RemoteBook) -> String {
        var name = (book.fileName as NSString).lastPathComponent
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        while name.hasPrefix(".") { name.removeFirst() }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == "." || name == ".." || (name as NSString).pathExtension.isEmpty {
            return "Book.\(book.format)"
        }
        return name
    }
}
