import Foundation
import Testing
@testable import RadarKit

struct RadarProtocolTests {
    @Test func recordsRoundTrip() throws {
        let book = RemoteBook(id: "b1", title: "Emma", author: "Jane Austen", format: "epub",
                              fileName: "Emma.epub", fileSize: 1234, progress: 0.4,
                              locatorJSON: "{\"chapter\":3}", contentHash: "ab12")
        let records: [RadarRecord] = [
            .message(.list(books: [book])),
            .message(.pairCancel),
            .message(.hello(device: DeviceInfo(id: "d", name: "Mac"), nonce: Data([1, 2]))),
            .message(.fileRequest(bookID: "b1", offset: 10)),
            .message(.error(code: .notFound, message: "gone")),
            .chunk(Data([1, 2, 3])),
        ]
        for record in records {
            #expect(try RadarRecord(decoding: record.encoded()) == record)
        }
    }

    @Test func unknownRecordIsRejected() {
        #expect(throws: RadarError.protocolViolation) { try RadarRecord(decoding: Data([9, 1])) }
        #expect(throws: RadarError.protocolViolation) { try RadarRecord(decoding: Data()) }
    }

    @Test func lengthPrefixRoundTrips() throws {
        let frame = Data(repeating: 7, count: 300)
        let prefixed = FrameCodec.prefixed(frame)
        #expect(prefixed.count == 304)
        #expect(try FrameCodec.length(ofHeader: prefixed.prefix(4)) == 300)
        #expect(prefixed.dropFirst(4) == frame)
    }

    @Test func oversizedFrameIsRejected() {
        #expect(throws: RadarError.protocolViolation) {
            try FrameCodec.length(ofHeader: Data([0xFF, 0xFF, 0xFF, 0xFF]))
        }
    }

    @Test func plainFrameLimitIsSixtyFourKiB() throws {
        #expect(RadarProtocol.maxPlainFrame == 64 * 1024)
        let atLimit = FrameCodec.prefixed(Data(count: RadarProtocol.maxPlainFrame)).prefix(4)
        let overLimit = FrameCodec.prefixed(Data(count: RadarProtocol.maxPlainFrame + 1)).prefix(4)
        #expect(try FrameCodec.length(ofHeader: atLimit, maxFrame: RadarProtocol.maxPlainFrame) == RadarProtocol.maxPlainFrame)
        #expect(throws: RadarError.protocolViolation) {
            try FrameCodec.length(ofHeader: overLimit, maxFrame: RadarProtocol.maxPlainFrame)
        }
        // Sealed frames keep the larger limit.
        #expect(try FrameCodec.length(ofHeader: overLimit) == RadarProtocol.maxPlainFrame + 1)
    }

    @Test(.timeLimit(.minutes(1))) func unencryptedMessagesAreCappedButSealedFramesAreNot() async throws {
        let (a, b) = await MemoryTransport.pair()
        let big = Data(count: RadarProtocol.maxPlainFrame + 1)
        try await a.send(big)
        await #expect(throws: RadarError.protocolViolation) { try await b.receiveMessage() }
        try await a.send(big)
        #expect(try await b.receive() == big)
    }
}
