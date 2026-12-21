import Foundation

/// What a shelf needs to know about a book. `Book` conforms in the app; the tests use a plain struct.
nonisolated protocol ShelfBook {
    var progress: Double { get }
    var isFinished: Bool { get }
    var isFavorite: Bool { get }
    var addedAt: Date { get }
    var lastOpenedAt: Date? { get }
}

/// The Library's shelves: which books each one holds and in what order.
nonisolated enum LibraryShelf: String, CaseIterable, Identifiable, Sendable {
    case continueReading, favorites, notStarted, finished

    var id: String { rawValue }

    /// The most books a shelf row shows; its header leads to the rest.
    static let limit = 20

    /// The books a shelf row shows, and how many the shelf holds in all.
    struct Row<B> {
        let books: [B]
        let total: Int
    }

    func contains(_ book: some ShelfBook) -> Bool {
        switch self {
        case .continueReading: book.progress > 0 && !book.isFinished
        case .favorites: book.isFavorite
        case .notStarted: book.progress == 0 && !book.isFinished
        case .finished: book.isFinished
        }
    }

    /// Every book on this shelf, in shelf order.
    func books<B: ShelfBook>(from all: [B]) -> [B] {
        let members = all.filter { contains($0) }
        switch self {
        case .notStarted: return members.sorted { $0.addedAt > $1.addedAt }
        case .continueReading, .favorites, .finished: return members.sorted(by: Self.openedFirst)
        }
    }

    /// The shelf's row, or nil when the shelf is hidden: it is empty, or it holds every book
    /// in the library and would only repeat the grid below.
    func row<B: ShelfBook>(from all: [B]) -> Row<B>? {
        let members = books(from: all)
        guard !members.isEmpty, members.count < all.count else { return nil }
        return Row(books: Array(members.prefix(Self.limit)), total: members.count)
    }

    /// Opened books by `lastOpenedAt`, newest first; then never-opened books by `addedAt`, newest first.
    private static func openedFirst<B: ShelfBook>(_ a: B, _ b: B) -> Bool {
        switch (a.lastOpenedAt, b.lastOpenedAt) {
        case let (x?, y?): x > y
        case (.some, nil): true
        case (nil, .some): false
        case (nil, nil): a.addedAt > b.addedAt
        }
    }
}
