import Foundation

nonisolated enum FB2Book {
    static func parseRoot(_ file: URL) throws -> XNode {
        let data = try Data(contentsOf: file)
        if let root = XMLTreeParser.parse(data), root.first("body") != nil { return root }
        // Fallback: re-encode legacy single-byte encodings to UTF-8.
        let head = String(decoding: data.prefix(200), as: UTF8.self).lowercased()
        var text: String?
        if head.contains("1251") { text = String(data: data, encoding: .windowsCP1251) }
        else if head.contains("koi8") { text = String(data: data, encoding: .init(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.KOI8_R.rawValue)))) }
        else if head.contains("1252") || head.contains("8859-1") { text = String(data: data, encoding: .windowsCP1252) }
        if text == nil { text = BookFiles.decodeText(data) }
        guard var s = text else { throw BookError.corrupted("FB2") }
        s = s.replacingOccurrences(of: "encoding=\"[^\"]+\"", with: "encoding=\"utf-8\"", options: .regularExpression)
        guard let root = XMLTreeParser.parse(Data(s.utf8), htmlEntities: true), root.first("body") != nil else {
            throw BookError.corrupted("FB2 XML")
        }
        return root
    }

    static func metadata(file: URL) throws -> BookMetadata {
        let root = try parseRoot(file)
        var m = BookMetadata()
        let info = root.first("description")?.first("title-info")
        m.title = info?.child("book-title")?.trimmedText
        m.author = info?.children("author").map(authorName).filter { !$0.isEmpty }.joined(separator: ", ")
        m.language = info?.child("lang")?.trimmedText
        m.series = info?.child("sequence").flatMap { s in
            s.attr("name").map { name in s.attr("number").map { "\(name) #\($0)" } ?? name }
        }
        m.summary = info?.child("annotation")?.trimmedText
        if let href = info?.child("coverpage")?.first("image")?.attr("href") {
            let id = href.hasPrefix("#") ? String(href.dropFirst()) : href
            if let bin = root.children("binary").first(where: { $0.attr("id") == id }),
               let data = Data(base64Encoded: bin.text, options: .ignoreUnknownCharacters) {
                m.cover = ImageUtil.coverData(from: data)
            }
        }
        return m
    }

    static func authorName(_ a: XNode) -> String {
        let parts = ["first-name", "middle-name", "last-name"].compactMap { a.child($0)?.trimmedText }.filter { !$0.isEmpty }
        if parts.isEmpty { return a.child("nickname")?.trimmedText ?? "" }
        return parts.joined(separator: " ")
    }

    static func build(file: URL, into dir: URL) throws -> WebBook {
        let root = try parseRoot(file)
        let lang = root.first("description")?.first("title-info")?.child("lang")?.trimmedText
        let outDir = dir.appending(path: "fb2")
        let htmlURL = outDir.appending(path: "book.html")
        var toc: [TOCEntry] = []

        let renderer = Renderer()
        var body = ""
        // Cover
        if let href = root.first("description")?.first("title-info")?.child("coverpage")?.first("image")?.attr("href") {
            let id = href.hasPrefix("#") ? String(href.dropFirst()) : href
            body += "<div class=\"lk-coverpage\"><img class=\"lk-cover\" src=\"img/\(HTMLText.escape(id))\" alt=\"\"/></div>"
        }
        for b in root.children("body") {
            let isNotes = b.attr("name") == "notes" || b.attr("name") == "comments"
            body += isNotes ? "<section class=\"lk-notes\">" : "<div class=\"lk-body\">"
            for child in b.elements {
                body += renderer.render(child, depth: 0, notes: isNotes)
            }
            body += isNotes ? "</section>" : "</div>"
        }
        toc = renderer.toc

        if !BookLoader.isReady(outDir) {
            try? FileManager.default.removeItem(at: outDir)
            let imgDir = outDir.appending(path: "img")
            try FileManager.default.createDirectory(at: imgDir, withIntermediateDirectories: true)
            for bin in root.children("binary") {
                guard let id = bin.attr("id"),
                      let data = Data(base64Encoded: bin.text, options: .ignoreUnknownCharacters) else { continue }
                try? data.write(to: imgDir.appending(path: id))
            }
            let title = root.first("description")?.first("title-info")?.child("book-title")?.trimmedText ?? "Book"
            try Data(HTMLText.document(title: title, body: body, lang: lang).utf8).write(to: htmlURL)
            BookLoader.markReady(outDir)
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: htmlURL.path)[.size] as? Int) ?? 1
        let rtl = ["ar", "he", "fa", "ur", "yi"].contains(String((lang ?? "").prefix(2)))
        return WebBook(root: outDir, chapters: [WebChapter(url: htmlURL, title: nil, weight: max(1, size))],
                       toc: toc, language: lang, rtl: rtl)
    }

    nonisolated final class Renderer {
        var toc: [TOCEntry] = []
        private var counter = 0

        var seenTopSection = false
        func render(_ n: XNode, depth: Int, notes: Bool) -> String {
            if n.isText { return HTMLText.escape(n.value) }
            let idAttr = n.attr("id").map { " id=\"\(HTMLText.escape($0))\"" } ?? ""
            switch n.name.lowercased() {
            case "section":
                var id = n.attr("id")
                if id == nil { counter += 1; id = "lk-s\(counter)" }
                if !notes, let t = n.child("title")?.trimmedText, !t.isEmpty {
                    toc.append(TOCEntry(title: String(t.prefix(140)), level: depth, locator: Locator(chapter: 0, anchor: id)))
                }
                // Top-level sections (chapters) start on a new page, like in a printed book.
                var pageBreak = ""
                if depth == 0 && !notes {
                    if seenTopSection { pageBreak = "<div class=\"lk-pb\"></div>" }
                    seenTopSection = true
                }
                return pageBreak + "<section id=\"\(HTMLText.escape(id!))\">" + inner(n, depth: depth + 1, notes: notes) + "</section>"
            case "title":
                let level = min(depth + 1, 6)
                let lines = n.children("p").map { inner($0, depth: depth, notes: notes) }
                let content = lines.isEmpty ? inner(n, depth: depth, notes: notes) : lines.joined(separator: "<br/>")
                return "<h\(level)\(idAttr)>\(content)</h\(level)>"
            case "subtitle": return "<p class=\"lk-subtitle\"\(idAttr)>\(inner(n, depth: depth, notes: notes))</p>"
            case "p": return "<p\(idAttr)>\(inner(n, depth: depth, notes: notes))</p>"
            case "emphasis": return "<em>\(inner(n, depth: depth, notes: notes))</em>"
            case "strong": return "<strong>\(inner(n, depth: depth, notes: notes))</strong>"
            case "strikethrough": return "<s>\(inner(n, depth: depth, notes: notes))</s>"
            case "sub": return "<sub>\(inner(n, depth: depth, notes: notes))</sub>"
            case "sup": return "<sup>\(inner(n, depth: depth, notes: notes))</sup>"
            case "code": return "<code>\(inner(n, depth: depth, notes: notes))</code>"
            case "empty-line": return "<br/>"
            case "epigraph": return "<blockquote class=\"lk-epigraph\"\(idAttr)>\(inner(n, depth: depth, notes: notes))</blockquote>"
            case "cite": return "<blockquote\(idAttr)>\(inner(n, depth: depth, notes: notes))</blockquote>"
            case "poem": return "<div class=\"lk-poem\"\(idAttr)>\(inner(n, depth: depth, notes: notes))</div>"
            case "stanza": return "<div class=\"lk-stanza\">\(inner(n, depth: depth, notes: notes))</div><br/>"
            case "v": return "<p class=\"lk-v\">\(inner(n, depth: depth, notes: notes))</p>"
            case "text-author": return "<p class=\"lk-author\">\(inner(n, depth: depth, notes: notes))</p>"
            case "date": return "<p class=\"lk-author\">\(inner(n, depth: depth, notes: notes))</p>"
            case "image":
                guard let href = n.attr("href") else { return "" }
                let id = href.hasPrefix("#") ? String(href.dropFirst()) : href
                return "<img src=\"img/\(HTMLText.escape(id))\" alt=\"\"/>"
            case "a":
                let href = n.attr("href") ?? "#"
                let isNote = n.attr("type") == "note"
                let content = inner(n, depth: depth, notes: notes)
                return isNote ? "<a class=\"lk-noteref\" href=\"\(HTMLText.escape(href))\"><sup>\(content)</sup></a>"
                              : "<a href=\"\(HTMLText.escape(href))\">\(content)</a>"
            case "table", "tr", "td", "th":
                let tag = n.name.lowercased()
                return "<\(tag)>\(inner(n, depth: depth, notes: notes))</\(tag)>"
            case "annotation":
                return "<div class=\"lk-annotation\">\(inner(n, depth: depth, notes: notes))</div>"
            default:
                return inner(n, depth: depth, notes: notes)
            }
        }

        private func inner(_ n: XNode, depth: Int, notes: Bool) -> String {
            var s = ""
            for c in n.children { s += render(c, depth: depth, notes: notes) }
            return s
        }
    }
}
