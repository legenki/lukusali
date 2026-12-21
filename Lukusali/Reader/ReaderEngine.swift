import Foundation
import SwiftUI
import SwiftData

nonisolated struct SearchHit: Identifiable, Hashable, Sendable {
    let id = UUID()
    let locator: Locator
    let snippet: String
    let matchRange: Range<Int>?
    let label: String
    /// Ordinal of the match inside its chapter (reflowable books).
    let ordinal: Int
}

/// A unit of text the speech engine reads (a chapter tail or a PDF page).
nonisolated struct SpeechUnit: Sendable {
    let text: String
    /// Offset of `text` inside the unit's own text index (UTF-16).
    let baseOffset: Int
}

nonisolated struct TextSelection: Equatable, Sendable {
    var text: String
    var start: Int
    var end: Int
}

/// An engine that draws page images and can clean them.
@MainActor
protocol PageCleanupTarget: AnyObject {
    func applyPageCleanup(_ settings: PageCleanupSettings)
}

@MainActor
protocol ReaderEngine: AnyObject {
    var progress: Double { get }
    var locator: Locator { get }
    var positionLabel: String { get }
    var toc: [TOCEntry] { get }
    var selection: TextSelection? { get set }
    var supportsTextFeatures: Bool { get }

    func go(to locator: Locator)
    func go(toProgress: Double)
    func nextPage()
    func previousPage()

    func search(_ query: String) async -> [SearchHit]
    func show(_ hit: SearchHit, query: String)
    func clearSearch()

    func speechUnit(fromVisible: Bool) async -> SpeechUnit?
    func highlightSpeech(range: NSRange?)
    func advanceForSpeech() async -> Bool

    func setAutoScroll(_ on: Bool)
    func applySettings(_ settings: ReaderSettings)
    func addHighlight(color: HighlightColor) -> (text: String, start: Int, end: Int, locator: Locator)?
    func refreshHighlights(_ items: [HighlightItem])
    func describe(_ locator: Locator) -> String
}

@Observable
final class ReaderSession {
    let book: Book
    let engine: any ReaderEngine
    let fileURL: URL
    var isAutoScrolling = false
    var footnote: String?

    init(book: Book, engine: any ReaderEngine, fileURL: URL) {
        self.book = book
        self.engine = engine
        self.fileURL = fileURL
    }

    var currentBookmark: BookmarkItem? {
        let loc = engine.locator
        return book.bookmarks.first { b in
            let l = b.locator
            if let p = loc.page { return l.page == p }
            return l.chapter == loc.chapter && abs(l.fraction - loc.fraction) < 0.02
        }
    }

    func toggleBookmark(context: ModelContext) {
        if let existing = currentBookmark {
            context.delete(existing)
        } else {
            let title = engine.positionLabel
            let item = BookmarkItem(title: title, locator: engine.locator, progress: engine.progress, book: book)
            context.insert(item)
        }
        try? context.save()
    }

    func saveProgress() {
        LibraryStore.shared.saveProgress(book, locator: engine.locator, progress: engine.progress, positionNote: engine.positionLabel)
    }

    func addHighlight(_ color: HighlightColor, context: ModelContext) {
        guard let h = engine.addHighlight(color: color) else { return }
        let item = HighlightItem(text: h.text, color: color, locator: h.locator, start: h.start, end: h.end, book: book)
        context.insert(item)
        try? context.save()
        engine.refreshHighlights(book.highlights)
        engine.selection = nil
    }

    func toggleAutoScroll() {
        isAutoScrolling.toggle()
        engine.setAutoScroll(isAutoScrolling)
    }

    static func open(book: Book) async throws -> ReaderSession {
        guard let url = LibraryStore.shared.url(for: book) else {
            throw BookError.unreadable(String(localized: "folder is not accessible"))
        }
        guard FileManager.default.fileExists(atPath: url.path) else { throw BookError.unreadable(book.fileName) }
        let cache = LibraryStore.cacheDirectory(for: book)
        let content = try await Task.detached(priority: .userInitiated) {
            try BookLoader.load(url: url, cacheDir: cache)
        }.value
        let engine: any ReaderEngine
        switch content {
        case .pdf(let file):
            guard let ctrl = PDFReaderController(url: file) else { throw BookError.corrupted("PDF") }
            engine = ctrl
        case .web(let web):
            engine = WebReaderController(book: web)
        case .comic(let comic):
            engine = ComicReaderController(book: comic)
        }
        engine.applySettings(SettingsStore.shared.reader)
        return ReaderSession(book: book, engine: engine, fileURL: url)
    }
}
