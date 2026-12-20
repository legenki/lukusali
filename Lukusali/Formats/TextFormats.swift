import Foundation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

nonisolated enum TextBook {
    private static let headingPattern = try! NSRegularExpression(
        pattern: "^\\s*((chapter|part|book|prologue|epilogue|глава|часть|книга|пролог|эпилог|розділ|kapitel|chapitre|capítulo|capitolo|luku|osa)\\b[^\\n]{0,80}|[IVXLC]{1,7}\\.?\\s*)$",
        options: [.caseInsensitive, .anchorsMatchLines])

    static func buildTXT(file: URL, into dir: URL) throws -> WebBook {
        let raw = BookFiles.decodeText(try Data(contentsOf: file))
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let title = file.deletingPathExtension().lastPathComponent
        let blankSeparated = text.components(separatedBy: "\n\n").count > max(8, text.components(separatedBy: "\n").count / 6)
        let blocks: [String] = blankSeparated
            ? text.components(separatedBy: "\n\n").map { $0.replacingOccurrences(of: "\n", with: " ") }
            : text.components(separatedBy: "\n")

        var chapters: [(title: String?, html: String)] = []
        var toc: [TOCEntry] = []
        var current = ""
        var currentTitle: String?
        func flush() {
            if !current.isEmpty {
                chapters.append((currentTitle, HTMLText.document(title: currentTitle ?? title, body: current)))
            }
            current = ""
        }
        for block in blocks {
            let line = block.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            let ns = line as NSString
            let isHeading = line.count < 90 && headingPattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil
            if isHeading {
                // A short untitled preamble (usually just the book title) stays with the first chapter
                // instead of becoming a near-empty page of its own.
                if chapters.isEmpty && currentTitle == nil && current.utf8.count < 600 {
                    current = current.replacingOccurrences(of: "<p>", with: "<p class=\"lk-subtitle\">")
                } else {
                    flush()
                }
                currentTitle = line
                toc.append(TOCEntry(title: line, level: 0, locator: Locator(chapter: chapters.count)))
                current += "<h2>\(HTMLText.escape(line))</h2>\n"
            } else {
                current += "<p>\(HTMLText.escape(line))</p>\n"
                if current.utf8.count > 160_000 { flush(); currentTitle = nil }
            }
        }
        flush()
        if chapters.isEmpty { chapters = [(nil, HTMLText.document(title: title, body: "<p></p>"))] }
        let out = dir.appending(path: "txt")
        let webChapters = try BookLoader.writeChapters(chapters, into: out)
        return WebBook(root: out, chapters: webChapters, toc: toc, language: nil, rtl: false)
    }

    static func buildHTML(file: URL, into dir: URL) throws -> WebBook {
        let html = BookFiles.decodeText(try Data(contentsOf: file))
        let (anchored, toc) = HTMLText.anchorHeadings(html, chapter: 0)
        let out = dir.appending(path: "html")
        let chapters = try BookLoader.writeChapters([(nil, anchored)], into: out)
        return WebBook(root: out, chapters: chapters, toc: toc, language: nil, rtl: false)
    }

    static func buildRTF(file: URL, into dir: URL) throws -> WebBook {
        let attributed = try NSAttributedString(url: file, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                documentAttributes: nil)
        let data = try attributed.data(from: NSRange(location: 0, length: attributed.length),
                                       documentAttributes: [.documentType: NSAttributedString.DocumentType.html])
        let html = normalizeCocoaHTML(String(decoding: data, as: UTF8.self))
        let (anchored, toc) = HTMLText.anchorHeadings(html, chapter: 0)
        let out = dir.appending(path: "rtf")
        let chapters = try BookLoader.writeChapters([(nil, anchored)], into: out)
        return WebBook(root: out, chapters: chapters, toc: toc, language: nil, rtl: false)
    }

    /// Cocoa's HTML writer pins every paragraph class to `font: 12.0px Times`. Make sizes relative
    /// to the body text (so the reader's font settings apply) and turn clearly larger, short
    /// paragraphs into headings so the book gets a table of contents.
    static func normalizeCocoaHTML(_ html: String) -> String {
        guard let rule = try? NSRegularExpression(pattern: "p\\.(p[0-9]+)\\s*\\{([^}]*)\\}"),
              let fontRe = try? NSRegularExpression(pattern: "font:\\s*(?:(?:bold|italic|normal)\\s+)*([0-9.]+)px[^;}]*;?") else { return html }
        let ns = html as NSString
        var sizes: [String: Double] = [:]
        for m in rule.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let body = ns.substring(with: m.range(at: 2)) as NSString
            if let f = fontRe.firstMatch(in: body as String, range: NSRange(location: 0, length: body.length)),
               let size = Double(body.substring(with: f.range(at: 1))) {
                sizes[ns.substring(with: m.range(at: 1))] = size
            }
        }
        // Body size = the size used by the most paragraphs.
        var usage: [Double: Int] = [:]
        for (cls, size) in sizes {
            usage[size, default: 0] += html.components(separatedBy: "class=\"\(cls)\"").count - 1
        }
        let base = usage.max { $0.value < $1.value }?.key ?? 12
        var out = html
        for (cls, size) in sizes {
            let ratio = size / base
            if ratio >= 1.3 {
                // <p class="pN">…</p> → <h2>…</h2> when short.
                if let re = try? NSRegularExpression(pattern: "<p class=\"\(cls)\">([\\s\\S]{0,300}?)</p>") {
                    out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out),
                                                      withTemplate: ratio >= 1.7 ? "<h1>$1</h1>" : "<h2>$1</h2>")
                }
            }
            out = out.replacingOccurrences(of: "(p\\.\(cls)\\s*\\{[^}]*?)font:[^;}]*;?",
                                           with: "$1font-size:\(String(format: "%.2f", ratio))em;", options: .regularExpression)
        }
        return out.replacingOccurrences(of: "-webkit-text-stroke:[^;}]*;?", with: "", options: .regularExpression)
    }
}

nonisolated enum DOCXBook {
    static func metadata(file: URL) throws -> BookMetadata {
        let zip = try ZipArchive(url: file)
        var m = BookMetadata()
        if let core = try? zip.data(for: "docProps/core.xml"), let root = XMLTreeParser.parse(core) {
            m.title = root.first("title")?.trimmedText
            m.author = root.first("creator")?.trimmedText
            m.language = root.first("language")?.trimmedText
        }
        return m
    }

    static func build(file: URL, into dir: URL) throws -> WebBook {
        let zip = try ZipArchive(url: file)
        guard let doc = XMLTreeParser.parse(try zip.data(for: "word/document.xml")),
              let body = doc.first("body") else { throw BookError.corrupted("DOCX") }
        var rels: [String: String] = [:]
        if let relData = try? zip.data(for: "word/_rels/document.xml.rels"), let relRoot = XMLTreeParser.parse(relData) {
            for r in relRoot.all("Relationship") {
                if let id = r.attr("Id"), let target = r.attr("Target") { rels[id] = ZipPath.resolve(base: "word", href: target) }
            }
        }
        let out = dir.appending(path: "docx")
        let imgDir = out.appending(path: "img")
        try FileManager.default.createDirectory(at: imgDir, withIntermediateDirectories: true)

        var html = ""
        var imageCount = 0
        func runs(_ p: XNode) -> String {
            var s = ""
            for r in p.all("r") {
                var t = ""
                for c in r.children where !c.isText {
                    switch c.name {
                    case "t": t += HTMLText.escape(c.text)
                    case "tab": t += "&emsp;"
                    case "br", "cr": t += "<br/>"
                    case "drawing", "pict":
                        if let blip = c.first("blip"), let rid = blip.attr("r:embed") ?? blip.attr("embed"),
                           let path = rels[rid], let data = try? zip.data(for: path) {
                            imageCount += 1
                            let name = "i\(imageCount).\((path as NSString).pathExtension)"
                            try? data.write(to: imgDir.appending(path: name))
                            t += "<img src=\"img/\(name)\" alt=\"\"/>"
                        }
                    default: break
                    }
                }
                if let pr = r.child("rPr") {
                    if pr.child("b") != nil { t = "<strong>\(t)</strong>" }
                    if pr.child("i") != nil { t = "<em>\(t)</em>" }
                    if pr.child("u") != nil { t = "<u>\(t)</u>" }
                    if pr.child("strike") != nil { t = "<s>\(t)</s>" }
                }
                s += t
            }
            return s
        }
        func paragraph(_ p: XNode) -> String {
            let style = p.child("pPr")?.child("pStyle")?.attr("val")?.lowercased() ?? ""
            let content = runs(p)
            if style.hasPrefix("heading") || style.hasPrefix("title") || style.contains("заголовок") {
                let level = min(6, max(1, Int(style.filter(\.isNumber)) ?? 1))
                return "<h\(level)>\(content)</h\(level)>"
            }
            if p.child("pPr")?.child("numPr") != nil { return "<p>•&nbsp;\(content)</p>" }
            return content.isEmpty ? "<p>&nbsp;</p>" : "<p>\(content)</p>"
        }
        for el in body.elements {
            switch el.name {
            case "p": html += paragraph(el) + "\n"
            case "tbl":
                html += "<table border=\"1\" style=\"border-collapse:collapse\">"
                for tr in el.children("tr") {
                    html += "<tr>"
                    for tc in tr.children("tc") { html += "<td>" + tc.children("p").map(paragraph).joined() + "</td>" }
                    html += "</tr>"
                }
                html += "</table>\n"
            default: break
            }
        }
        let (anchored, toc) = HTMLText.anchorHeadings(HTMLText.document(title: file.deletingPathExtension().lastPathComponent, body: html), chapter: 0)
        let chapters = try BookLoader.writeChapters([(nil, anchored)], into: out)
        return WebBook(root: out, chapters: chapters, toc: toc, language: nil, rtl: false)
    }
}
