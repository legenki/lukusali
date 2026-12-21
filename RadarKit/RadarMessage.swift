import Foundation

public enum RadarProtocol {
    public static let version = 1
    public static let serviceType = "_lukusali._tcp"
    public static let chunkSize = 256 * 1024
    /// Largest frame of a sealed session (a book list can be large).
    public static let maxFrame = 16 * 1024 * 1024
    /// Largest unencrypted frame: the first message, the greeting and the linking messages.
    /// Kept small so a device that has not proved a link cannot make this one buffer much.
    public static let maxPlainFrame = 64 * 1024
}

public struct DeviceInfo: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var version: Int

    public init(id: String, name: String, version: Int = RadarProtocol.version) {
        self.id = id
        self.name = name
        self.version = version
    }
}

/// A book as another device describes it.
public struct RemoteBook: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var author: String
    public var format: String
    public var fileName: String
    public var fileSize: Int64
    public var progress: Double
    public var locatorJSON: String?
    public var contentHash: String?

    public init(id: String, title: String, author: String, format: String, fileName: String,
                fileSize: Int64, progress: Double, locatorJSON: String?, contentHash: String?) {
        self.id = id
        self.title = title
        self.author = author
        self.format = format
        self.fileName = fileName
        self.fileSize = fileSize
        self.progress = progress
        self.locatorJSON = locatorJSON
        self.contentHash = contentHash
    }
}

public enum RadarErrorCode: String, Codable, Sendable {
    case notFound, busy, badRequest, failed
    /// Sent before hanging up on a greeting from a device this one has no link for.
    case notLinked
}

public enum RadarMessage: Codable, Equatable, Sendable {
    // Linking, unencrypted.
    case pairHello(device: DeviceInfo, commitment: Data)
    case pairKey(device: DeviceInfo, publicKey: Data, nonce: Data)
    case pairReveal(publicKey: Data, nonce: Data)
    case pairConfirm(proof: Data)
    case pairCancel
    /// The link is stored on the sending side. Each side keeps the link only once the other has said so too.
    case pairSaved
    // Greeting of a linked device, unencrypted.
    case hello(device: DeviceInfo, nonce: Data)
    // Everything below travels encrypted.
    case listRequest
    case list(books: [RemoteBook])
    case coverRequest(bookID: String)
    case cover(bookID: String, data: Data?)
    case fileRequest(bookID: String, offset: Int64)
    case fileEnd(bookID: String, sha256: String)
    case error(code: RadarErrorCode, message: String)
}

/// What one frame carries: a message, or a piece of a file.
public enum RadarRecord: Equatable, Sendable {
    case message(RadarMessage)
    case chunk(Data)

    public func encoded() throws -> Data {
        switch self {
        case .message(let message):
            var data = Data([0])
            data.append(try JSONEncoder().encode(message))
            return data
        case .chunk(let chunk):
            var data = Data([1])
            data.append(chunk)
            return data
        }
    }

    public init(decoding data: Data) throws {
        guard let tag = data.first else { throw RadarError.protocolViolation }
        let body = Data(data.dropFirst())
        switch tag {
        case 0:
            guard let message = try? JSONDecoder().decode(RadarMessage.self, from: body) else {
                throw RadarError.protocolViolation
            }
            self = .message(message)
        case 1:
            self = .chunk(body)
        default:
            throw RadarError.protocolViolation
        }
    }
}

public enum RadarError: Error, Equatable, Sendable {
    case closed
    case protocolViolation
    case notLinked
    case unknownPeer
    case cancelled
    case hashMismatch
    case peer(RadarErrorCode, String)
}

/// Frames on a byte stream: a 4-byte big-endian length, then the frame.
public enum FrameCodec {
    public static func prefixed(_ frame: Data) -> Data {
        let n = UInt32(frame.count)
        var out = Data([UInt8(n >> 24), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)])
        out.append(frame)
        return out
    }

    public static func length(ofHeader header: Data, maxFrame: Int = RadarProtocol.maxFrame) throws -> Int {
        guard header.count == 4 else { throw RadarError.protocolViolation }
        let n = header.reduce(0) { ($0 << 8) | Int($1) }
        guard n <= maxFrame else { throw RadarError.protocolViolation }
        return n
    }
}
