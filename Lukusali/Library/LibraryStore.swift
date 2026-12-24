import Foundation
import SwiftData
import SwiftUI
import Security
import RadarKit

@Observable
final class LibraryStore {
    static let shared = LibraryStore()

    @ObservationIgnored private(set) var container: ModelContainer!
    var isScanning = false
    var scanProgress: String = ""
    var lastError: String?

    @ObservationIgnored private var folderURLs: [UUID: URL] = [:]

    var context: ModelContext { container.mainContext }

    func attach(container: ModelContainer) {
        self.container = container
        removeCatalogsOnce()
    }

    // MARK: Paths

    static var documents: URL { URL.documentsDirectory }

    /// Root for books that live inside the app.
    static var libraryRoot: URL {
        #if os(iOS)
        return documents
        #else
        return documents.appending(path: "Books")
        #endif
    }

    static var importDirectory: URL {
        #if os(iOS)
        return documents.appending(path: "Books")
        #else
        return libraryRoot
        #endif
    }

    static var recordingsDirectory: URL { documents.appending(path: "Recordings") }
    static var cacheRoot: URL { URL.cachesDirectory.appending(path: "Books") }

    static func cacheDirectory(for book: Book) -> URL { cacheRoot.appending(path: book.uid.uuidString) }

    nonisolated private static let skippedFolders: Set<String> = ["Recordings", "Inbox", ".Trash"]

    // MARK: Lookup

    func book(uid: UUID) -> Book? {
        let d = FetchDescriptor<Book>(predicate: #Predicate { $0.uid == uid })
        return try? context.fetch(d).first
    }

    func url(for book: Book) -> URL? {
        if let fid = book.folderID {
            guard let folder = folderURL(id: fid) else { return nil }
            return folder.appending(path: book.relativePath)
        }
        return Self.libraryRoot.appending(path: book.relativePath)
    }

    func folderURL(id: UUID) -> URL? {
        if let u = folderURLs[id] { return u }
        let d = FetchDescriptor<WatchedFolder>(predicate: #Predicate { $0.uid == id })
        guard let folder = try? context.fetch(d).first else { return nil }
        return folderURL(folder)
    }

    func folderURL(_ folder: WatchedFolder) -> URL? {
        if let u = folderURLs[folder.uid] { return u }
        var stale = false
        #if os(macOS)
        let options: URL.BookmarkResolutionOptions = [.withSecurityScope]
        #else
        let options: URL.BookmarkResolutionOptions = []
        #endif
        guard let url = try? URL(resolvingBookmarkData: folder.bookmarkData, options: options, relativeTo: nil, bookmarkDataIsStale: &stale) else {
            return nil
        }
        _ = url.startAccessingSecurityScopedResource()
        if stale, let fresh = try? Self.makeBookmark(url) { folder.bookmarkData = fresh }
        folderURLs[folder.uid] = url
        return url
    }

    static func makeBookmark(_ url: URL) throws -> Data {
        #if os(macOS)
        return try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        #else
        return try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        #endif
    }

    // MARK: Import

    @discardableResult
    func importFiles(_ urls: [URL]) async -> [Book] {
        var result: [Book] = []
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.importDirectory, withIntermediateDirectories: true)
        for src in urls {
            let scoped = src.startAccessingSecurityScopedResource()
            defer { if scoped { src.stopAccessingSecurityScopedResource() } }
            guard BookFormat.isSupported(src) else {
                lastError = String(localized: "Unsupported file: \(src.lastPathComponent)")
                continue
            }
            // Already inside the library?
            if src.standardizedFileURL.path.hasPrefix(Self.libraryRoot.standardizedFileURL.path) {
                let rel = relativePath(of: src, in: Self.libraryRoot)
                if let existing = existingBook(folderID: nil, relativePath: rel) { result.append(existing); continue }
                if let b = await addBook(at: src, folderID: nil, relativePath: rel) { result.append(b) }
                continue
            }
            let dst = uniqueDestination(for: src.lastPathComponent, in: Self.importDirectory)
            do {
                try fm.copyItem(at: src, to: dst)
            } catch {
                lastError = error.localizedDescription
                continue
            }
            let rel = relativePath(of: dst, in: Self.libraryRoot)
            if let b = await addBook(at: dst, folderID: nil, relativePath: rel) { result.append(b) }
        }
        try? context.save()
        return result
    }

    /// Handles files opened from Finder / Files / share sheet.
    func importAndOpen(_ url: URL) async {
        guard url.isFileURL else { return }
        var books: [Book] = []
        // Opening a file that is already in the library opens that book instead of adding a copy.
        if let existing = await existingBook(withContentsOf: url) { books = [existing] }
        else { books = await importFiles([url]) }
        // Files app moves "Open in" copies into Documents/Inbox; clean it up.
        if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
        if let b = books.first { ReaderRouter.shared.open(b) }
    }

    private func uniqueDestination(for name: String, in dir: URL) -> URL {
        var dst = dir.appending(path: name)
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var n = 2
        while FileManager.default.fileExists(atPath: dst.path) {
            dst = dir.appending(path: ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return dst
    }

    private func relativePath(of url: URL, in root: URL) -> String {
        let p = url.standardizedFileURL.path
        let r = root.standardizedFileURL.path
        guard p.hasPrefix(r) else { return url.lastPathComponent }
        return String(p.dropFirst(r.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func existingBook(folderID: UUID?, relativePath: String) -> Book? {
        let d = FetchDescriptor<Book>(predicate: #Predicate { $0.relativePath == relativePath })
        return (try? context.fetch(d))?.first { $0.folderID == folderID }
    }

    /// The library's book with the same contents as `url`, if its file is still there; of several, the last opened.
    private func existingBook(withContentsOf url: URL) async -> Book? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) else { return nil }
        let candidates = ((try? context.fetch(FetchDescriptor<Book>(predicate: #Predicate { $0.fileSize == size }, sortBy: [SortDescriptor(\.lastOpenedAt, order: .reverse)]))) ?? [])
            .filter { self.url(for: $0).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
        guard !candidates.isEmpty,
              let hash = await Task.detached(priority: .userInitiated, operation: { try? FileHasher.sha256(of: url) }).value
        else { return nil }
        for book in candidates {
            // Books added before hashes were kept may lack one.
            if book.contentHash == nil, let file = self.url(for: book) {
                book.contentHash = await Task.detached(priority: .userInitiated) { try? FileHasher.sha256(of: file) }.value
            }
            if book.contentHash == hash { return book }
        }
        return nil
    }

    private func addBook(at url: URL, folderID: UUID?, relativePath: String) async -> Book? {
        let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let tempID = UUID()
        let cache = Self.cacheRoot.appending(path: tempID.uuidString)
        let (format, meta) = await Task.detached(priority: .utility) {
            MetadataExtractor.extract(url: url, cacheDir: cache)
        }.value
        let book = Book(title: meta.title ?? url.deletingPathExtension().lastPathComponent,
                        author: meta.author ?? "", format: format,
                        relativePath: relativePath, folderID: folderID, fileSize: size)
        book.uid = tempID
        book.language = meta.language
        book.series = meta.series
        book.summary = meta.summary
        book.coverData = meta.cover
        book.contentHash = await Task.detached(priority: .utility) { try? FileHasher.sha256(of: url) }.value
        context.insert(book)
        return book
    }

    // MARK: Folders

    func addFolder(_ url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        do {
            let data = try Self.makeBookmark(url)
            let folder = WatchedFolder(name: url.lastPathComponent, bookmarkData: data)
            context.insert(folder)
            folderURLs[folder.uid] = url
            try? context.save()
            await scan(folder: folder)
        } catch {
            if scoped { url.stopAccessingSecurityScopedResource() }
            lastError = error.localizedDescription
        }
    }

    func removeFolder(_ folder: WatchedFolder) {
        let id = folder.uid
        let d = FetchDescriptor<Book>(predicate: #Predicate { $0.folderID == id })
        for b in (try? context.fetch(d)) ?? [] { delete(b, removeFile: false) }
        if let u = folderURLs.removeValue(forKey: id) { u.stopAccessingSecurityScopedResource() }
        context.delete(folder)
        try? context.save()
    }

    // MARK: Scanning

    func scanAll() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false; scanProgress = "" }
        await scan(root: Self.libraryRoot, folderID: nil)
        let folders = (try? context.fetch(FetchDescriptor<WatchedFolder>())) ?? []
        for f in folders { await scan(folder: f) }
        try? context.save()
    }

    func scan(folder: WatchedFolder) async {
        guard let url = folderURL(folder) else { return }
        await scan(root: url, folderID: folder.uid)
        folder.lastScan = .now
    }

    private func scan(root: URL, folderID: UUID?) async {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let found = await Task.detached(priority: .utility) { () -> [String] in
            Self.listBooks(in: root)
        }.value
        let all = (try? context.fetch(FetchDescriptor<Book>())) ?? []
        let mine = all.filter { $0.folderID == folderID }
        // Books imported before author/title were read from file names.
        for b in mine where b.author.isEmpty && b.title == FileNameMetadata.plainTitle(b.fileName) {
            let parsed = FileNameMetadata.parse(b.fileName)
            if let a = parsed.author { b.author = a; b.title = parsed.title }
        }
        let known = Set(mine.map(\.relativePath))
        let foundSet = Set(found)
        // Remove books whose files have disappeared.
        for b in mine where !foundSet.contains(b.relativePath) {
            delete(b, removeFile: false)
        }
        var added = 0
        for rel in found where !known.contains(rel) {
            scanProgress = rel
            _ = await addBook(at: root.appending(path: rel), folderID: folderID, relativePath: rel)
            added += 1
            if added % 20 == 0 { try? context.save() }
        }
    }

    nonisolated private static func listBooks(in root: URL) -> [String] {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
                                    options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [String] = []
        let rootPath = root.standardizedFileURL.path
        while let item = e.nextObject() as? URL {
            if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                if skippedFolders.contains(item.lastPathComponent) { e.skipDescendants() }
                continue
            }
            guard BookFormat.isSupported(item) else { continue }
            let p = item.standardizedFileURL.path
            guard p.hasPrefix(rootPath) else { continue }
            out.append(String(p.dropFirst(rootPath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")))
            if out.count > 20_000 { break }
        }
        return out
    }

    // MARK: Editing

    func delete(_ book: Book, removeFile: Bool) {
        if removeFile, let u = url(for: book) { try? FileManager.default.removeItem(at: u) }
        try? FileManager.default.removeItem(at: Self.cacheDirectory(for: book))
        CoverCache.shared.invalidate(book.uid.uuidString)
        context.delete(book)
        try? context.save()
    }

    func saveProgress(_ book: Book, locator: Locator, progress: Double, positionNote: String? = nil) {
        book.locatorJSON = locator.json
        if let positionNote { book.positionNote = positionNote }
        book.progress = min(1, max(0, progress))
        book.lastOpenedAt = .now
        if progress > 0.995 { book.isFinished = true }
    }

    func clearCaches() {
        try? FileManager.default.removeItem(at: Self.cacheRoot)
    }

    func allTags() -> [String] {
        let books = (try? context.fetch(FetchDescriptor<Book>())) ?? []
        return Array(Set(books.flatMap(\.tags))).sorted()
    }

    /// Catalogs were removed; on the first launch without them, delete their rows and saved logins.
    private func removeCatalogsOnce() {
        let key = "catalogs.removed"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        do {
            try context.delete(model: OPDSCatalog.self)
            try context.save()
        } catch {
            return // Try again on the next launch.
        }
        Self.deleteCatalogLogins()
        UserDefaults.standard.removeObject(forKey: "catalogs.seeded")
        UserDefaults.standard.set(true, forKey: key)
    }

    /// Deletes every login the catalogs kept in the Keychain (service `app.lukusali.reader.opds`).
    nonisolated private static func deleteCatalogLogins() {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "app.lukusali.reader.opds"]
        // The macOS file keychain can delete one match per call, so repeat until nothing is left.
        var attempts = 1000
        while attempts > 0, SecItemDelete(query as CFDictionary) == errSecSuccess { attempts -= 1 }
    }

    // MARK: Reading activity

    private func readingDay(_ day: Date) -> ReadingDay {
        if let existing = try? context.fetch(FetchDescriptor<ReadingDay>(predicate: #Predicate { $0.day == day })).first {
            return existing
        }
        let created = ReadingDay(day: day)
        context.insert(created)
        return created
    }

    /// Adds counted seconds (already split by day) and pages read.
    func addReading(seconds: [(day: Date, seconds: Int)], pages: Int, pagesDay: Date) {
        for part in seconds { readingDay(part.day).seconds += part.seconds }
        if pages > 0 { readingDay(pagesDay).pages += pages }
        try? context.save()
    }

    func addReadingSpeed(_ book: Book, seconds: Double, progress: Double) {
        guard seconds > 0 else { return }
        book.readSeconds += seconds
        book.readProgress += max(0, progress)
        try? context.save()
    }

    /// Deletes all reading activity and every book's reading speed.
    func clearReadingActivity() {
        // Delete row by row rather than in a batch, so @Query views (the Today card) refresh.
        for day in (try? context.fetch(FetchDescriptor<ReadingDay>())) ?? [] {
            context.delete(day)
        }
        for book in (try? context.fetch(FetchDescriptor<Book>())) ?? [] {
            book.readSeconds = 0
            book.readProgress = 0
        }
        try? context.save()
    }
}

// MARK: - Router

nonisolated struct ReaderRequest: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var bookID: UUID
    var locator: Locator?
}

@Observable
final class ReaderRouter {
    static let shared = ReaderRouter()
    var presented: ReaderRequest?

    func open(_ book: Book, at locator: Locator? = nil) {
        book.lastOpenedAt = .now
        presented = ReaderRequest(bookID: book.uid, locator: locator)
    }
}

#if os(macOS)
/// Keeps every book in one reader window on the Mac.
@MainActor
final class ReaderWindows {
    static let shared = ReaderWindows()

    /// One reader window. `jump` is a place in the book asked for while the window was already open.
    @Observable
    final class Window {
        fileprivate(set) var jump: ReaderRequest?
    }

    private struct Entry {
        let request: ReaderRequest
        weak var window: Window?
    }

    private var entries: [UUID: Entry] = [:]

    /// The request to pass to `openWindow`. For a book that is already open it is the request of its
    /// window, so SwiftUI brings that window forward instead of opening another one.
    func resolve(_ request: ReaderRequest) -> ReaderRequest {
        guard let entry = entries[request.bookID], let window = entry.window else { return request }
        if request.locator != nil { window.jump = request }
        return entry.request
    }

    /// Makes `window` the book's only window. Returns false when the book is open in another one,
    /// which happens when macOS restores several windows of the same book.
    func claim(_ request: ReaderRequest, for window: Window) -> Bool {
        if let entry = entries[request.bookID], let owner = entry.window, owner !== window, entry.request.id != request.id {
            return false
        }
        entries[request.bookID] = Entry(request: request, window: window)
        return true
    }

    func release(_ request: ReaderRequest, by window: Window) {
        if entries[request.bookID]?.window === window { entries[request.bookID] = nil }
    }
}
#endif
