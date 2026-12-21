import Foundation
import SwiftData
import UniformTypeIdentifiers

// MARK: - Format

nonisolated enum BookFormat: String, Codable, CaseIterable, Sendable, Identifiable {
    case pdf, epub, fb2, mobi, txt, html, rtf, docx, cbz, cbr, djvu

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .mobi: "MOBI/AZW"
        case .djvu: "DjVu"
        default: rawValue.uppercased()
        }
    }

    var symbol: String {
        switch self {
        case .pdf: "doc.richtext"
        case .epub, .fb2, .mobi: "book.closed"
        case .txt: "doc.plaintext"
        case .html: "globe"
        case .rtf, .docx: "doc.text"
        case .cbz, .cbr: "photo.stack"
        case .djvu: "doc.viewfinder"
        }
    }

    /// Detects a format from a file name. `.zip` wrappers return nil here: use `isArchiveWrapper`.
    static func detect(_ url: URL) -> BookFormat? {
        detect(fileName: url.lastPathComponent)
    }

    static func detect(fileName: String) -> BookFormat? {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "pdf": .pdf
        case "epub": .epub
        case "fb2": .fb2
        case "mobi", "azw", "azw3", "prc": .mobi
        case "txt", "text", "md", "markdown": .txt
        case "html", "htm", "xhtml": .html
        case "rtf": .rtf
        case "docx": .docx
        case "cbz": .cbz
        case "cbr", "cb7", "cbt": .cbr
        case "djvu", "djv": .djvu
        default: nil
        }
    }

    static func isArchiveWrapper(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "zip"
    }

    static func isSupported(_ url: URL) -> Bool {
        detect(url) != nil || isArchiveWrapper(url)
    }

    static var importableTypes: [UTType] {
        var types: [UTType] = [.pdf, .epub, .plainText, .html, .rtf, .zip]
        for ext in ["fb2", "mobi", "azw", "azw3", "prc", "cbz", "cbr", "cb7", "cbt", "djvu", "djv", "docx", "md"] {
            if let t = UTType(filenameExtension: ext) { types.append(t) }
        }
        return types
    }
}

// MARK: - Locator

/// A position inside a book. PDFs and comics use `page`; reflowable books use `chapter` + `fraction`.
nonisolated struct Locator: Codable, Hashable, Sendable {
    var chapter: Int = 0
    var fraction: Double = 0
    var page: Int?
    var anchor: String?
    /// For search / text targets inside a chapter.
    var textOffset: Int?

    static let start = Locator()

    var json: String? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    init(chapter: Int = 0, fraction: Double = 0, page: Int? = nil, anchor: String? = nil, textOffset: Int? = nil) {
        self.chapter = chapter
        self.fraction = fraction
        self.page = page
        self.anchor = anchor
        self.textOffset = textOffset
    }

    init?(json: String?) {
        guard let json, let data = json.data(using: .utf8),
              let value = try? JSONDecoder().decode(Locator.self, from: data) else { return nil }
        self = value
    }
}

// MARK: - SwiftData models

@Model
final class Book {
    @Attribute(.unique) var uid: UUID
    var title: String
    var author: String
    var formatRaw: String
    /// Path relative to the library root (local books) or to the watched folder.
    var relativePath: String
    var folderID: UUID?
    var fileSize: Int64
    var addedAt: Date
    var lastOpenedAt: Date?
    var progress: Double
    var locatorJSON: String?
    var isFavorite: Bool
    var isFinished: Bool
    var tags: [String]
    var language: String?
    var series: String?
    var summary: String?
    /// SHA-256 of the file, lowercase hex. Recognises the same book on another device.
    var contentHash: String?
    /// This book's page cleanup (`PageCleanupMode` raw value) and strength; nil until chosen.
    var pageCleanupRaw: String?
    var pageCleanupStrength: Double?
    /// Where the reader last stopped, as a label such as "Chapter 4"; shown on the library cards.
    var positionNote: String?
    /// Seconds spent and progress covered while reading time was counted; give the reading speed.
    var readSeconds: Double = 0
    var readProgress: Double = 0
    @Attribute(.externalStorage) var coverData: Data?

    @Relationship(deleteRule: .cascade, inverse: \BookmarkItem.book) var bookmarks: [BookmarkItem] = []
    @Relationship(deleteRule: .cascade, inverse: \HighlightItem.book) var highlights: [HighlightItem] = []

    init(title: String, author: String, format: BookFormat, relativePath: String, folderID: UUID?, fileSize: Int64) {
        self.uid = UUID()
        self.title = title
        self.author = author
        self.formatRaw = format.rawValue
        self.relativePath = relativePath
        self.folderID = folderID
        self.fileSize = fileSize
        self.addedAt = .now
        self.progress = 0
        self.isFavorite = false
        self.isFinished = false
        self.tags = []
    }

    var format: BookFormat { BookFormat(rawValue: formatRaw) ?? .txt }
    var locator: Locator? { Locator(json: locatorJSON) }
    var fileName: String { (relativePath as NSString).lastPathComponent }
    var displayAuthor: String { author.isEmpty ? String(localized: "Unknown author") : author }
}

extension Book {
    /// The book's own page cleanup, or nil when none was chosen for it.
    var pageCleanup: PageCleanupSettings? {
        get {
            guard let mode = pageCleanupRaw.flatMap(PageCleanupMode.init(rawValue:)) else { return nil }
            return PageCleanupSettings(mode: mode, strength: pageCleanupStrength ?? PageCleanupSettings().strength)
        }
        set {
            pageCleanupRaw = newValue?.mode.rawValue
            pageCleanupStrength = newValue?.strength
        }
    }
}

/// Reading on this device for one local day. Never synced or sent anywhere.
@Model
final class ReadingDay {
    @Attribute(.unique) var day: Date
    var seconds: Int
    var pages: Int

    init(day: Date, seconds: Int = 0, pages: Int = 0) {
        self.day = day
        self.seconds = seconds
        self.pages = pages
    }
}

@Model
final class BookmarkItem {
    @Attribute(.unique) var uid: UUID
    var createdAt: Date
    var title: String
    var note: String
    var locatorJSON: String
    var progress: Double
    var book: Book?

    init(title: String, note: String = "", locator: Locator, progress: Double, book: Book) {
        self.uid = UUID()
        self.createdAt = .now
        self.title = title
        self.note = note
        self.locatorJSON = locator.json ?? "{}"
        self.progress = progress
        self.book = book
    }

    var locator: Locator { Locator(json: locatorJSON) ?? .start }
}

nonisolated enum HighlightColor: String, Codable, CaseIterable, Sendable, Identifiable {
    case yellow, green, blue, pink, underline
    var id: String { rawValue }
}

@Model
final class HighlightItem {
    @Attribute(.unique) var uid: UUID
    var createdAt: Date
    var text: String
    var note: String
    var colorRaw: String
    var locatorJSON: String
    /// Character range in the chapter's text index (reflowable books).
    var start: Int
    var end: Int
    var book: Book?

    init(text: String, note: String = "", color: HighlightColor, locator: Locator, start: Int, end: Int, book: Book) {
        self.uid = UUID()
        self.createdAt = .now
        self.text = text
        self.note = note
        self.colorRaw = color.rawValue
        self.locatorJSON = locator.json ?? "{}"
        self.start = start
        self.end = end
        self.book = book
    }

    var color: HighlightColor { HighlightColor(rawValue: colorRaw) ?? .yellow }
    var locator: Locator { Locator(json: locatorJSON) ?? .start }
}

@Model
final class WatchedFolder {
    @Attribute(.unique) var uid: UUID
    var name: String
    var bookmarkData: Data
    var addedAt: Date
    var lastScan: Date?

    init(name: String, bookmarkData: Data) {
        self.uid = UUID()
        self.name = name
        self.bookmarkData = bookmarkData
        self.addedAt = .now
    }
}

/// Unused since OPDS catalogs were removed. It stays in the SwiftData schema because dropping a model
/// forces a store migration, and if that failed `LukusaliApp` would fall back to an empty in-memory library.
/// `LibraryStore.removeCatalogsOnce()` deletes its rows.
@Model
final class OPDSCatalog {
    @Attribute(.unique) var uid: UUID
    var title: String
    var urlString: String
    var order: Int
    var username: String?

    init(title: String, urlString: String, order: Int) {
        self.uid = UUID()
        self.title = title
        self.urlString = urlString
        self.order = order
    }
}
