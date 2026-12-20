import Foundation
import PDFKit

nonisolated struct TOCEntry: Identifiable, Sendable, Hashable {
    let id = UUID()
    let title: String
    let level: Int
    let locator: Locator
}

nonisolated struct WebChapter: Sendable, Hashable {
    let url: URL
    let title: String?
    let weight: Int
}

/// A reflowable book rendered as HTML files inside `root`.
nonisolated struct WebBook: Sendable {
    let root: URL
    let chapters: [WebChapter]
    let toc: [TOCEntry]
    let language: String?
    let rtl: Bool
}

/// Page images of a comic or a scanned (DjVu) book.
nonisolated protocol PageSource: Sendable {
    var count: Int { get }
    func image(at index: Int, maxPixel: Int) -> CGImage?
    /// Searchable text of a page (DjVu OCR layer); nil for plain images.
    func text(at index: Int) -> String?
    var hasText: Bool { get }
}

nonisolated extension PageSource {
    func text(at index: Int) -> String? { nil }
    var hasText: Bool { false }
}

nonisolated struct ZipPageSource: PageSource {
    let archive: ZipArchive
    let pages: [ZipEntry]
    var count: Int { pages.count }
    func image(at index: Int, maxPixel: Int) -> CGImage? {
        guard pages.indices.contains(index), let d = try? archive.data(for: pages[index]) else { return nil }
        return ImageUtil.cgImage(from: d, maxPixel: maxPixel)
    }
}

/// Pages already unpacked to files (RAR, 7z and tar comics).
nonisolated struct FilePageSource: PageSource {
    let files: [URL]
    var count: Int { files.count }
    func image(at index: Int, maxPixel: Int) -> CGImage? {
        guard files.indices.contains(index), let d = try? Data(contentsOf: files[index], options: .alwaysMapped) else { return nil }
        return ImageUtil.cgImage(from: d, maxPixel: maxPixel)
    }
}

nonisolated struct ComicBook: Sendable {
    let source: any PageSource
    var toc: [TOCEntry] = []
    /// Scanned books get a paper backdrop rather than the comic's black one.
    var isScan = false
}

nonisolated enum LoadedContent: Sendable {
    case pdf(URL)
    case web(WebBook)
    case comic(ComicBook)
}

nonisolated struct BookMetadata: Sendable {
    var title: String?
    var author: String?
    var language: String?
    var series: String?
    var summary: String?
    var cover: Data?
}

nonisolated enum BookFiles {
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "bmp", "heic", "avif"]

    /// If `url` is a `.zip` wrapper, extracts the first supported book inside it to `cacheDir`.
    static func unwrap(_ url: URL, cacheDir: URL) throws -> (URL, BookFormat) {
        if let f = BookFormat.detect(url) { return (url, f) }
        guard BookFormat.isArchiveWrapper(url) else { throw BookError.unsupported(url.pathExtension) }
        let zip = try ZipArchive(url: url)
        let images = zip.entries.filter { imageExtensions.contains(($0.path as NSString).pathExtension.lowercased()) }
        if let inner = zip.entries.first(where: { !$0.isDirectory && BookFormat.detect(fileName: $0.path) != nil }) {
            let name = (inner.path as NSString).lastPathComponent
            let dir = cacheDir.appending(path: "unzipped")
            let dst = dir.appending(path: name)
            if !FileManager.default.fileExists(atPath: dst.path) {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try zip.data(for: inner).write(to: dst)
            }
            return (dst, BookFormat.detect(dst) ?? .txt)
        }
        if images.count > 1 { return (url, .cbz) }
        throw BookError.unsupported(String(localized: "no book found in the archive"))
    }

    static func decodeText(_ data: Data) -> String {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return String(decoding: data.dropFirst(3), as: UTF8.self) }
        if data.starts(with: [0xFF, 0xFE]) { return String(data: data, encoding: .utf16LittleEndian) ?? "" }
        if data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16BigEndian) ?? "" }
        if let s = String(data: data, encoding: .utf8) { return s }
        // Heuristic: Cyrillic single-byte texts are very common for this kind of reader.
        let high = data.prefix(4096).filter { $0 >= 0xC0 }.count
        if high > 20, let s = String(data: data, encoding: .windowsCP1251) { return s }
        return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }
}

nonisolated enum BookLoader {
    /// Bump when a format's rendered output changes, so cached renders are rebuilt.
    static let renderVersion = "render-v9"

    static func load(url: URL, cacheDir: URL) throws -> LoadedContent {
        let (file, format) = try BookFiles.unwrap(url, cacheDir: cacheDir)
        let out = cacheDir.appending(path: renderVersion)
        // Drop renders made by older versions of the app.
        if let items = try? FileManager.default.contentsOfDirectory(atPath: cacheDir.path) {
            for name in items where name.hasPrefix("render-v") && name != renderVersion {
                try? FileManager.default.removeItem(at: cacheDir.appending(path: name))
            }
        }
        switch format {
        case .pdf:
            return .pdf(file)
        case .cbz, .cbr:
            // Go by content, not extension: renamed .cbr/.cbz files are common.
            if let zip = try? ZipArchive(url: file) {
                let order = ComicPages.ordered(zip.entries.filter { !$0.isDirectory }.map(\.path))
                let byPath = Dictionary(zip.entries.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
                let pages = order.compactMap { byPath[$0] }
                guard !pages.isEmpty else { throw BookError.corrupted(String(localized: "no images")) }
                return .comic(ComicBook(source: ZipPageSource(archive: zip, pages: pages)))
            }
            let files = try ComicPages.unpack(file, into: out.appending(path: "pages"))
            return .comic(ComicBook(source: FilePageSource(files: files)))
        case .epub:
            return .web(try EPUBBook.build(file: file, into: out))
        case .fb2:
            return .web(try FB2Book.build(file: file, into: out))
        case .mobi:
            return .web(try MOBIBook.build(file: file, into: out))
        case .txt:
            return .web(try TextBook.buildTXT(file: file, into: out))
        case .html:
            return .web(try TextBook.buildHTML(file: file, into: out))
        case .rtf:
            return .web(try TextBook.buildRTF(file: file, into: out))
        case .docx:
            return .web(try DOCXBook.build(file: file, into: out))
        case .djvu:
            let doc = try DjVuDocument(url: file)
            guard doc.count > 0 else { throw BookError.corrupted(String(localized: "no pages")) }
            return .comic(ComicBook(source: doc, toc: doc.outline(), isScan: true))
        }
    }

    /// Writes chapter HTML files and returns them as `WebChapter`s.
    static func writeChapters(_ htmls: [(title: String?, html: String)], into dir: URL) throws -> [WebChapter] {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var chapters: [WebChapter] = []
        for (i, item) in htmls.enumerated() {
            let url = dir.appending(path: "ch\(i).html")
            try htmlData(item.html).write(to: url)
            chapters.append(WebChapter(url: url, title: item.title, weight: max(1, item.html.utf8.count)))
        }
        return chapters
    }

    /// UTF-8 bytes with a byte-order mark. The BOM wins over any `<meta charset>` the source
    /// declared (we re-encode everything to UTF-8) and over WebKit's Latin-1 default.
    static func htmlData(_ html: String) -> Data {
        Data([0xEF, 0xBB, 0xBF]) + Data(html.utf8)
    }

    static func isReady(_ dir: URL) -> Bool {
        FileManager.default.fileExists(atPath: dir.appending(path: ".ready").path)
    }

    static func markReady(_ dir: URL) {
        FileManager.default.createFile(atPath: dir.appending(path: ".ready").path, contents: Data())
    }
}

nonisolated enum MetadataExtractor {
    static func extract(url: URL, cacheDir: URL) -> (BookFormat, BookMetadata) {
        var meta = BookMetadata()
        var format = BookFormat.detect(url) ?? .txt
        do {
            let (file, f) = try BookFiles.unwrap(url, cacheDir: cacheDir)
            format = f
            switch f {
            case .pdf: meta = pdf(file)
            case .epub: meta = (try? EPUBBook.metadata(file: file)) ?? meta
            case .fb2: meta = (try? FB2Book.metadata(file: file)) ?? meta
            case .mobi: meta = (try? MOBIBook.metadata(file: file)) ?? meta
            case .cbz, .cbr: meta = comic(file)
            case .docx: meta = (try? DOCXBook.metadata(file: file)) ?? meta
            case .html: meta = html(file)
            case .djvu: meta = DjVuDocument.metadata(file: file)
            case .txt, .rtf: break
            }
        } catch {}
        if meta.title?.trimmingCharacters(in: .whitespaces).isEmpty ?? true {
            let parsed = FileNameMetadata.parse(url.lastPathComponent)
            meta.title = parsed.title
            if meta.author?.trimmingCharacters(in: .whitespaces).isEmpty ?? true { meta.author = parsed.author }
        }
        return (format, meta)
    }

    private static func pdf(_ url: URL) -> BookMetadata {
        var m = BookMetadata()
        guard let doc = PDFDocument(url: url) else { return m }
        let attrs = doc.documentAttributes ?? [:]
        m.title = attrs[PDFDocumentAttribute.titleAttribute] as? String
        m.author = attrs[PDFDocumentAttribute.authorAttribute] as? String
        if let page = doc.page(at: 0) {
            let thumb = page.thumbnail(of: CGSize(width: 400, height: 560), for: .cropBox)
            if let cg = ImageUtil.cgImage(thumb) { m.cover = ImageUtil.jpegData(cg) }
        }
        return m
    }

    private static func comic(_ url: URL) -> BookMetadata {
        var m = BookMetadata()
        if let data = ComicPages.firstPageData(url) { m.cover = ImageUtil.coverData(from: data) }
        return m
    }

    private static func html(_ url: URL) -> BookMetadata {
        var m = BookMetadata()
        if let data = try? Data(contentsOf: url) {
            let s = BookFiles.decodeText(data.prefix(20_000))
            if let r = s.range(of: "<title>([\\s\\S]*?)</title>", options: [.regularExpression, .caseInsensitive]) {
                m.title = HTMLText.plainText(fromHTML: "<body>" + s[r])
            }
            func meta(_ name: String) -> String? {
                let pattern = "<meta[^>]+name=[\"']\(name)[\"'][^>]+content=[\"']([^\"']*)[\"']"
                guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                      let hit = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
                      let r = Range(hit.range(at: 1), in: s) else { return nil }
                let v = HTMLText.decodeEntities(String(s[r])).trimmingCharacters(in: .whitespaces)
                return v.isEmpty ? nil : v
            }
            m.author = meta("author") ?? meta("dc.creator")
            m.summary = meta("description")
            if let r = s.range(of: "<html[^>]+lang=[\"']([^\"']+)[\"']", options: [.regularExpression, .caseInsensitive]) {
                m.language = String(s[r]).components(separatedBy: CharacterSet(charactersIn: "\"'")).dropFirst().first
            }
        }
        return m
    }
}

/// Author and title from file names such as "Успенский Э. - Смешной слонёнок - 1965.djvu",
/// "Tolkien, J.R.R. - The Hobbit (1937).epub" or "Jane_Austen_-_Emma.txt".
nonisolated enum FileNameMetadata {
    struct Result: Equatable, Sendable { var title: String; var author: String? }

    /// The title used when nothing is parsed: the bare file name, as earlier versions stored it.
    static func plainTitle(_ fileName: String) -> String {
        var name = (fileName as NSString).deletingPathExtension
        if name.lowercased().hasSuffix(".fb2") { name = String(name.dropLast(4)) }
        return name.replacingOccurrences(of: "_", with: " ")
    }

    static func parse(_ fileName: String) -> Result {
        let plain = plainTitle(fileName)
        var name = plain.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        // A trailing year: "… (1990)", "… [1990]", "…, 1990".
        name = name.replacingOccurrences(of: "[\\s,]*[\\(\\[]\\s*(1[5-9]|20)\\d\\d\\s*[\\)\\]]$", with: "", options: .regularExpression)
        // Illustrator notes: "(худ. Мазрухо И.)", "(ill. Smith J.)".
        name = name.replacingOccurrences(of: "\\s*[\\(\\[]\\s*(худ|худож|илл|ил|ill|illus)\\.?[^\\)\\]]*[\\)\\]]", with: "",
                                         options: [.regularExpression, .caseInsensitive])
        var parts = name.components(separatedBy: " - ")
            .flatMap { $0.components(separatedBy: " – ") }
            .flatMap { $0.components(separatedBy: " — ") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        // "… - 1990" as its own part.
        if parts.count > 1, let last = parts.last, isYear(last) { parts.removeLast() }
        guard parts.count >= 2 else { return Result(title: parts.first ?? plain, author: nil) }

        let first = parts[0], last = parts[parts.count - 1]
        if looksLikeAuthor(first) && !(looksLikeInitialsName(last) && !looksLikeInitialsName(first)) {
            return Result(title: parts.dropFirst().joined(separator: " - "), author: first)
        }
        if looksLikeAuthor(last) {
            return Result(title: parts.dropLast().joined(separator: " - "), author: last)
        }
        return Result(title: name, author: nil)
    }

    private static func isYear(_ s: String) -> Bool {
        s.range(of: "^[\\(\\[]?(1[5-9]|20)\\d\\d[\\)\\]]?$", options: .regularExpression) != nil
    }

    /// One or more people's names: no digits, every comma- or "&"-separated name 1–4 words, each
    /// word starting with a capital letter (or a lowercase particle such as "de", "van", "фон").
    static func looksLikeAuthor(_ s: String) -> Bool {
        guard s.count <= 80, s.rangeOfCharacter(from: .decimalDigits) == nil,
              s.rangeOfCharacter(from: .letters) != nil else { return false }
        let particles: Set<String> = ["de", "da", "di", "del", "der", "van", "von", "le", "la", "du", "фон", "де", "ван"]
        let names = s.components(separatedBy: CharacterSet(charactersIn: ",;&"))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !names.isEmpty, names.count <= 6 else { return false }
        for n in names {
            let words = n.split(separator: " ")
            guard (1...4).contains(words.count) else { return false }
            // Initials after a "Surname, I." comma split are a name of their own.
            for w in words where !particles.contains(w.lowercased()) {
                guard let c = w.first, c.isUppercase else { return false }
            }
        }
        // A single capitalised word ("Contents") is too weak on its own unless it has initials.
        if names.count == 1, names[0].split(separator: " ").count == 1 { return looksLikeInitialsName(s) }
        return true
    }

    /// "Успенский Э.", "Э. Успенский", "Tolkien J.R.R.": a name with initials.
    static func looksLikeInitialsName(_ s: String) -> Bool {
        s.range(of: "(^|\\s|,)\\p{Lu}\\.", options: .regularExpression) != nil
    }
}
