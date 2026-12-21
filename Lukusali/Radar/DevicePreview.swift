import Foundation
import RadarKit

/// What the Devices screen shows for a linked device: its first five books and how many it has,
/// remembered so they can be shown while the device is away.
nonisolated struct DevicePreview: Codable, Equatable, Sendable {
    static let maxEntries = 5
    /// A preview is fetched again after this long, or whenever the Devices screen is reopened.
    static let refreshInterval: TimeInterval = 600

    struct Entry: Codable, Equatable, Sendable {
        var id: String
        var title: String
        var author: String
        var format: String
        var progress: Double
        /// File name of the stored cover inside the device's preview folder; nil when it had none.
        var coverFile: String?

        var isInProgress: Bool { progress > 0 && progress < 1 }
    }

    var deviceID: String
    var totalBooks: Int
    var entries: [Entry]
    var fetchedAt: Date

    /// Keeps the first five books in the order the device sent them (its Library order).
    static func make(deviceID: String, books: [RemoteBook], fetchedAt: Date) -> DevicePreview {
        let entries = books.prefix(maxEntries).map {
            Entry(id: $0.id, title: $0.title, author: $0.author, format: $0.format, progress: $0.progress, coverFile: nil)
        }
        return DevicePreview(deviceID: deviceID, totalBooks: books.count, entries: Array(entries), fetchedAt: fetchedAt)
    }

    static func shouldRefresh(last: Date?, now: Date, screenReopened: Bool) -> Bool {
        guard let last, !screenReopened else { return true }
        return now.timeIntervalSince(last) >= refreshInterval
    }
}
