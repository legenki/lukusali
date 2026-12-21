import Foundation
import Testing

private struct FakeBook: ShelfBook {
    var name: String
    var progress: Double = 0
    var isFinished = false
    var isFavorite = false
    var addedAt: Date = day(0)
    var lastOpenedAt: Date? = nil
}

private func day(_ n: Int) -> Date { Date(timeIntervalSince1970: Double(n) * 86_400) }

@Suite struct LibraryShelfTests {
    @Test func continueReadingHoldsStartedUnfinishedBooksNewestOpenedFirst() {
        let older = FakeBook(name: "older", progress: 0.3, lastOpenedAt: day(1))
        let newer = FakeBook(name: "newer", progress: 0.6, lastOpenedAt: day(3))
        let done = FakeBook(name: "done", progress: 1, isFinished: true, lastOpenedAt: day(5))
        let fresh = FakeBook(name: "fresh")
        #expect(LibraryShelf.continueReading.books(from: [older, newer, done, fresh]).map(\.name) == ["newer", "older"])
    }

    @Test func favoritesPutNeverOpenedBooksLastNewestAddedFirst() {
        let opened = FakeBook(name: "opened", isFavorite: true, addedAt: day(1), lastOpenedAt: day(2))
        let openedLater = FakeBook(name: "openedLater", isFavorite: true, addedAt: day(1), lastOpenedAt: day(4))
        let addedEarly = FakeBook(name: "addedEarly", isFavorite: true, addedAt: day(1))
        let addedLate = FakeBook(name: "addedLate", isFavorite: true, addedAt: day(9))
        let plain = FakeBook(name: "plain", lastOpenedAt: day(8))
        #expect(LibraryShelf.favorites.books(from: [addedEarly, opened, plain, addedLate, openedLater]).map(\.name)
                == ["openedLater", "opened", "addedLate", "addedEarly"])
    }

    @Test func notStartedHoldsUnopenedUnfinishedBooksNewestAddedFirst() {
        let early = FakeBook(name: "early", addedAt: day(1))
        let late = FakeBook(name: "late", addedAt: day(5))
        let started = FakeBook(name: "started", progress: 0.1, addedAt: day(9))
        let finishedUnread = FakeBook(name: "finishedUnread", isFinished: true, addedAt: day(9))
        #expect(LibraryShelf.notStarted.books(from: [early, started, late, finishedUnread]).map(\.name) == ["late", "early"])
    }

    @Test func finishedPutsNeverOpenedBooksLast() {
        let never = FakeBook(name: "never", progress: 1, isFinished: true, addedAt: day(9))
        let read = FakeBook(name: "read", progress: 1, isFinished: true, lastOpenedAt: day(1))
        let readLater = FakeBook(name: "readLater", progress: 1, isFinished: true, lastOpenedAt: day(3))
        let reading = FakeBook(name: "reading", progress: 0.5, lastOpenedAt: day(7))
        #expect(LibraryShelf.finished.books(from: [never, read, reading, readLater]).map(\.name) == ["readLater", "read", "never"])
    }

    @Test func emptyShelfHasNoRow() {
        let books = [FakeBook(name: "a"), FakeBook(name: "b")]
        #expect(LibraryShelf.finished.row(from: books) == nil)
    }

    @Test func shelfHoldingEveryBookHasNoRow() {
        let books = [FakeBook(name: "a", addedAt: day(1)), FakeBook(name: "b", addedAt: day(2))]
        #expect(LibraryShelf.notStarted.row(from: books) == nil)
    }

    @Test func rowShowsAtMostTwentyBooksAndCountsThemAll() throws {
        let unread = (0..<25).map { FakeBook(name: "u\($0)", addedAt: day($0)) }
        let reading = FakeBook(name: "reading", progress: 0.5, lastOpenedAt: day(1))
        let row = try #require(LibraryShelf.notStarted.row(from: unread + [reading]))
        #expect(row.total == 25)
        #expect(row.books.count == LibraryShelf.limit)
        #expect(row.books.first?.name == "u24")
    }
}
