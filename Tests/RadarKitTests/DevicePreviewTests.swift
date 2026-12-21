import Foundation
import Testing
import RadarKit

private func book(_ id: String, progress: Double = 0) -> RemoteBook {
    RemoteBook(id: id, title: "Title \(id)", author: "Author", format: "epub", fileName: "\(id).epub",
               fileSize: 1, progress: progress, locatorJSON: nil, contentHash: nil)
}

@Suite struct DevicePreviewTests {
    @Test func keepsFirstFiveInOrderAndTheTotal() {
        let books = (1...8).map { book("\($0)") }
        let preview = DevicePreview.make(deviceID: "d", books: books, fetchedAt: Date(timeIntervalSince1970: 0))
        #expect(preview.totalBooks == 8)
        #expect(preview.entries.map(\.id) == ["1", "2", "3", "4", "5"])
        #expect(preview.entries.allSatisfy { $0.coverFile == nil })
    }

    @Test func fewerThanFiveKeepsAll() {
        let preview = DevicePreview.make(deviceID: "d", books: [book("a"), book("b")], fetchedAt: .now)
        #expect(preview.entries.count == 2 && preview.totalBooks == 2)
    }

    @Test func inProgressIsBetweenZeroAndOne() {
        let p = DevicePreview.make(deviceID: "d", books: [book("a", progress: 0.4), book("b", progress: 0), book("c", progress: 1)], fetchedAt: .now)
        #expect(p.entries.map(\.isInProgress) == [true, false, false])
    }

    @Test func roundTripsThroughJSON() throws {
        let p = DevicePreview.make(deviceID: "d", books: [book("a", progress: 0.5)], fetchedAt: Date(timeIntervalSince1970: 1000))
        let data = try JSONEncoder().encode(p)
        #expect(try JSONDecoder().decode(DevicePreview.self, from: data) == p)
    }

    @Test func refreshesAfterTenMinutesOrWhenTheScreenReopens() {
        let t = Date(timeIntervalSince1970: 10_000)
        #expect(DevicePreview.shouldRefresh(last: nil, now: t, screenReopened: false))
        #expect(!DevicePreview.shouldRefresh(last: t.addingTimeInterval(-599), now: t, screenReopened: false))
        #expect(DevicePreview.shouldRefresh(last: t.addingTimeInterval(-600), now: t, screenReopened: false))
        #expect(DevicePreview.shouldRefresh(last: t.addingTimeInterval(-5), now: t, screenReopened: true))
    }
}
