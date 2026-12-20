import Foundation

nonisolated struct OPDSLink: Hashable, Sendable {
    let rel: String
    let href: URL
    let type: String
    let title: String?

    var isAcquisition: Bool { rel.hasPrefix("http://opds-spec.org/acquisition") }
    var isNavigation: Bool {
        type.contains("profile=opds-catalog") || type.contains("application/atom+xml") || type.contains("opds+json")
    }
    var isImage: Bool { rel.contains("opds-spec.org/image") || rel.contains("thumbnail") || rel == "http://opds-spec.org/cover" }

    var formatLabel: String {
        let t = type.lowercased()
        if t.contains("epub") { return t.contains("noimages") ? "EPUB (no images)" : "EPUB" }
        if t.contains("pdf") { return "PDF" }
        if t.contains("fb2") || t.contains("fictionbook") { return t.contains("zip") ? "FB2.ZIP" : "FB2" }
        if t.contains("mobipocket") || t.contains("x-mobi") { return "MOBI" }
        if t.contains("azw") || t.contains("kindle") { return "AZW3" }
        if t.contains("plain") { return "TXT" }
        if t.contains("html") { return "HTML" }
        if t.contains("rtf") { return "RTF" }
        if t.contains("djvu") { return "DJVU" }
        if t.contains("cbr") || t.contains("rar") { return "CBR" }
        if t.contains("cb7") || t.contains("7z") { return "CB7" }
        if t.contains("cbz") || t.contains("comicbook") { return "CBZ" }
        if t.contains("zip") { return "ZIP" }
        return title ?? (href.pathExtension.isEmpty ? type : href.pathExtension.uppercased())
    }

    var suggestedExtension: String {
        switch formatLabel {
        case "EPUB", "EPUB (no images)": "epub"
        case "PDF": "pdf"
        case "FB2": "fb2"
        case "FB2.ZIP": "fb2.zip"
        case "MOBI": "mobi"
        case "AZW3": "azw3"
        case "TXT": "txt"
        case "HTML": "html"
        case "RTF": "rtf"
        case "CBZ": "cbz"
        case "CBR": "cbr"
        case "CB7": "cb7"
        case "DJVU": "djvu"
        case "ZIP": "zip"
        default: href.pathExtension.isEmpty ? "epub" : href.pathExtension
        }
    }
}

nonisolated struct OPDSEntry: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let authors: [String]
    let summary: String?
    let links: [OPDSLink]
    let categories: [String]

    var acquisitions: [OPDSLink] { links.filter(\.isAcquisition) }
    var navigation: OPDSLink? {
        acquisitions.isEmpty ? (links.first { $0.isNavigation && $0.rel != "self" } ?? links.first { $0.rel == "subsection" || $0.rel.isEmpty }) : nil
    }
    var thumbnail: URL? {
        (links.first { $0.rel.contains("thumbnail") } ?? links.first(where: \.isImage))?.href
    }
    var isPublication: Bool { !acquisitions.isEmpty }
}

nonisolated struct OPDSFeed: Sendable {
    var title: String
    var entries: [OPDSEntry]
    var next: URL?
    var searchLink: OPDSLink?
}

nonisolated enum OPDSParser {
    static func parse(_ data: Data, base: URL) throws -> OPDSFeed {
        guard let root = XMLTreeParser.parse(data, htmlEntities: true), root.name == "feed" else {
            throw BookError.corrupted(String(localized: "not an OPDS feed"))
        }
        func links(_ node: XNode) -> [OPDSLink] {
            node.children("link").compactMap { l in
                guard let href = l.attr("href"), let url = URL(string: href, relativeTo: base)?.absoluteURL else { return nil }
                return OPDSLink(rel: l.attr("rel") ?? "", href: url, type: l.attr("type") ?? "", title: l.attr("title"))
            }
        }
        let feedLinks = links(root)
        var feed = OPDSFeed(title: root.child("title")?.trimmedText ?? "", entries: [])
        feed.next = feedLinks.first { $0.rel == "next" }?.href
        feed.searchLink = feedLinks.first { $0.rel == "search" && $0.type.contains("atom") }
            ?? feedLinks.first { $0.rel == "search" }
        for e in root.children("entry") {
            let summary = (e.child("summary") ?? e.child("content")).map { HTMLText.plainText(fromHTML: "<body>" + HTMLText.decodeEntities($0.text)) }
            feed.entries.append(OPDSEntry(
                id: e.child("id")?.trimmedText ?? UUID().uuidString,
                title: e.child("title")?.trimmedText ?? "—",
                authors: e.children("author").compactMap { $0.child("name")?.trimmedText },
                summary: summary?.isEmpty == true ? nil : summary,
                links: links(e),
                categories: e.children("category").compactMap { $0.attr("label") ?? $0.attr("term") }))
        }
        return feed
    }

    /// Parses an OpenSearch description and returns its Atom template.
    static func searchTemplate(_ data: Data) -> String? {
        guard let root = XMLTreeParser.parse(data) else { return nil }
        let urls = root.all("Url")
        return (urls.first { ($0.attr("type") ?? "").contains("atom") } ?? urls.first)?.attr("template")
    }
}

nonisolated enum OPDSClient {
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.httpAdditionalHeaders = ["User-Agent": "Lukusali/1.0 (OPDS reader)"]
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c)
    }()

    static func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        if let auth = OPDSCredentials.authorization(for: url) { r.setValue(auth, forHTTPHeaderField: "Authorization") }
        return r
    }

    static func check(_ response: URLResponse, _ url: URL) throws {
        guard let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) else { return }
        if http.statusCode == 401 || http.statusCode == 403 && OPDSCredentials.login(for: url) == nil {
            throw OPDSError.needsLogin(hadLogin: OPDSCredentials.login(for: url) != nil)
        }
        throw OPDSError.http(http.statusCode)
    }

    static func fetch(_ url: URL) async throws -> OPDSFeed {
        let (data, response) = try await session.data(for: request(url))
        try check(response, url)
        return try OPDSParser.parse(data, base: response.url ?? url)
    }

    static func searchURL(for link: OPDSLink, query: String) async throws -> URL? {
        var template: String?
        if link.type.contains("opensearchdescription") {
            let (data, _) = try await session.data(for: request(link.href))
            template = OPDSParser.searchTemplate(data)
        } else {
            template = link.href.absoluteString.removingPercentEncoding
        }
        guard let t = template else { return nil }
        let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let filled = t.replacingOccurrences(of: "{searchTerms}", with: q)
            .replacingOccurrences(of: "{searchTerms?}", with: q)
            .replacingOccurrences(of: "\\{[^}]*\\}", with: "", options: .regularExpression)
        return URL(string: filled, relativeTo: link.href)?.absoluteURL
    }

    /// Downloads a publication into a temporary file named after the entry.
    static func download(_ link: OPDSLink, title: String) async throws -> URL {
        let (tmp, response) = try await session.download(for: request(link.href))
        try check(response, link.href)
        var name = response.suggestedFilename ?? ""
        if name.isEmpty || BookFormat.detect(fileName: name) == nil && !name.lowercased().hasSuffix(".zip") {
            let safe = title.replacingOccurrences(of: "[/\\\\:*?\"<>|]", with: " ", options: .regularExpression).prefix(80)
            name = "\(safe).\(link.suggestedExtension)"
        }
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dst = dir.appending(path: name)
        try FileManager.default.moveItem(at: tmp, to: dst)
        return dst
    }
}
