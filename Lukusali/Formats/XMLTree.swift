import Foundation

/// A tiny DOM built with XMLParser. Element names are stored without namespace prefixes.
nonisolated final class XNode: @unchecked Sendable {
    let name: String
    let qName: String
    var attributes: [String: String]
    var children: [XNode] = []
    weak var parent: XNode?
    /// Only for text nodes (name == "#text").
    var value: String = ""

    init(qName: String, attributes: [String: String] = [:]) {
        self.qName = qName
        if let colon = qName.lastIndex(of: ":") {
            name = String(qName[qName.index(after: colon)...])
        } else {
            name = qName
        }
        var attrs = attributes
        for (k, v) in attributes {
            if let colon = k.lastIndex(of: ":") {
                let local = String(k[k.index(after: colon)...])
                if attrs[local] == nil { attrs[local] = v }
            }
        }
        self.attributes = attrs
    }

    var isText: Bool { name == "#text" }

    func attr(_ key: String) -> String? { attributes[key] }

    func child(_ name: String) -> XNode? {
        children.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    func children(_ name: String) -> [XNode] {
        children.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    var elements: [XNode] { children.filter { !$0.isText } }

    /// First descendant (depth-first) with the given local name.
    func first(_ name: String) -> XNode? {
        for c in children where !c.isText {
            if c.name.caseInsensitiveCompare(name) == .orderedSame { return c }
            if let hit = c.first(name) { return hit }
        }
        return nil
    }

    func all(_ name: String) -> [XNode] {
        var out: [XNode] = []
        func walk(_ n: XNode) {
            for c in n.children where !c.isText {
                if c.name.caseInsensitiveCompare(name) == .orderedSame { out.append(c) }
                walk(c)
            }
        }
        walk(self)
        return out
    }

    var text: String {
        if isText { return value }
        var s = ""
        for c in children { s += c.text }
        return s
    }

    var trimmedText: String {
        text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

nonisolated final class XMLTreeParser: NSObject, XMLParserDelegate {
    private var stack: [XNode] = []
    private var root: XNode?
    private var textBuffer = ""

    static func parse(_ data: Data, htmlEntities: Bool = false) -> XNode? {
        var input = data
        if htmlEntities { input = sanitizeEntities(data) }
        let p = XMLParser(data: input)
        let d = XMLTreeParser()
        p.delegate = d
        p.shouldProcessNamespaces = false
        p.shouldResolveExternalEntities = false
        _ = p.parse()
        d.flushText()
        return d.root
    }

    private func flushText() {
        guard !textBuffer.isEmpty, let top = stack.last else { textBuffer = ""; return }
        let t = XNode(qName: "#text")
        t.value = textBuffer
        t.parent = top
        top.children.append(t)
        textBuffer = ""
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        flushText()
        let node = XNode(qName: elementName, attributes: attributeDict)
        if let top = stack.last {
            node.parent = top
            top.children.append(node)
        } else if root == nil {
            root = node
        }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        flushText()
        if !stack.isEmpty { stack.removeLast() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        textBuffer += String(data: CDATABlock, encoding: .utf8) ?? ""
    }

    private static let entityMap: [String: String] = [
        "nbsp": "#160", "copy": "#169", "reg": "#174", "mdash": "#8212", "ndash": "#8211",
        "laquo": "#171", "raquo": "#187", "hellip": "#8230", "rsquo": "#8217", "lsquo": "#8216",
        "rdquo": "#8221", "ldquo": "#8220", "bdquo": "#8222", "middot": "#183", "bull": "#8226",
        "shy": "#173", "thinsp": "#8201", "ensp": "#8194", "emsp": "#8195", "trade": "#8482",
        "deg": "#176", "times": "#215", "sect": "#167", "para": "#182", "eacute": "#233",
    ]

    /// Replaces HTML named entities that XML does not know with numeric references.
    static func sanitizeEntities(_ data: Data) -> Data {
        guard var s = String(data: data, encoding: .utf8) else { return data }
        for (name, num) in entityMap where s.contains("&\(name);") {
            s = s.replacingOccurrences(of: "&\(name);", with: "&\(num);")
        }
        return Data(s.utf8)
    }
}

nonisolated enum HTMLText {
    static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.append(ch)
            }
        }
        return out
    }

    /// Very small tag stripper used for search indexes and snippets.
    static func plainText(fromHTML html: String) -> String {
        var s = html
        if let bodyStart = s.range(of: "<body", options: .caseInsensitive),
           let close = s.range(of: ">", range: bodyStart.upperBound..<s.endIndex) {
            s = String(s[close.upperBound...])
        }
        s = s.replacingOccurrences(of: "<(script|style)[^>]*>[\\s\\S]*?</\\1>", with: " ", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        s = decodeEntities(s)
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var r = s.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&mdash;", with: "—").replacingOccurrences(of: "&ndash;", with: "–")
            .replacingOccurrences(of: "&hellip;", with: "…")
        if let regex = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);") {
            let ns = r as NSString
            var result = ""
            var last = 0
            for m in regex.matches(in: r, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let hex = ns.substring(with: m.range(at: 1)) == "x"
                let num = ns.substring(with: m.range(at: 2))
                if let v = UInt32(num, radix: hex ? 16 : 10), let sc = Unicode.Scalar(v) {
                    result.unicodeScalars.append(sc)
                }
                last = m.range.location + m.range.length
            }
            result += ns.substring(from: last)
            r = result
        }
        return r.replacingOccurrences(of: "&amp;", with: "&")
    }

    static func document(title: String, body: String, lang: String? = nil, extraHead: String = "") -> String {
        """
        <!DOCTYPE html>
        <html\(lang.map { " lang=\"\($0)\"" } ?? "")><head><meta charset="utf-8"/>
        <meta name="viewport" content="width=device-width, initial-scale=1"/>
        <title>\(escape(title))</title>
        <style>
        .lk-poem{margin:1em 2em}.lk-v{margin:0;text-indent:0}.lk-epigraph{margin:1em 0 1em 30%;font-style:italic}
        .lk-author{text-align:right;font-style:italic}.lk-subtitle{text-align:center;font-weight:600}
        .lk-cover{display:block;margin:0 auto;max-width:100%}.lk-notes{font-size:.9em}
        h1,h2,h3,h4{text-align:center}
        </style>
        \(extraHead)
        </head><body>
        \(body)
        </body></html>
        """
    }

    /// Adds ids to h1–h3 headings and returns TOC entries.
    static func anchorHeadings(_ html: String, chapter: Int, prefix: String = "lk-h") -> (String, [TOCEntry]) {
        guard let regex = try? NSRegularExpression(pattern: "<h([1-3])([^>]*)>([\\s\\S]*?)</h\\1>", options: [.caseInsensitive]) else {
            return (html, [])
        }
        let ns = html as NSString
        var out = ""
        var last = 0
        var toc: [TOCEntry] = []
        var n = 0
        for m in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let level = Int(ns.substring(with: m.range(at: 1))) ?? 1
            var attrs = ns.substring(with: m.range(at: 2))
            let inner = ns.substring(with: m.range(at: 3))
            let title = plainText(fromHTML: "<body>" + inner)
            var id: String
            if let idMatch = attrs.range(of: "id=[\"']([^\"']+)[\"']", options: .regularExpression) {
                id = String(attrs[idMatch]).replacingOccurrences(of: "id=", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            } else {
                n += 1
                id = "\(prefix)\(chapter)-\(n)"
                attrs += " id=\"\(id)\""
            }
            out += "<h\(level)\(attrs)>\(inner)</h\(level)>"
            if !title.isEmpty {
                toc.append(TOCEntry(title: String(title.prefix(120)), level: level - 1,
                                    locator: Locator(chapter: chapter, anchor: id)))
            }
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return (out, toc)
    }
}
