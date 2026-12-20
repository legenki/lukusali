import Foundation

/// Mobipocket / Kindle (PalmDOC-compressed) reader.
nonisolated struct MOBIFile {
    let data: Data
    let recordOffsets: [Int]
    let compression: Int
    let textRecordCount: Int
    let encodingUTF8: Bool
    let firstImageIndex: Int
    let extraFlags: Int
    let title: String?
    var exth: [Int: [Data]] = [:]

    init(url: URL) throws {
        data = try Data(contentsOf: url, options: .alwaysMapped)
        guard data.count > 78 else { throw BookError.corrupted("MOBI") }
        let d = data
        func u16(_ o: Int) -> Int { o + 2 <= d.count ? Int(d[o]) << 8 | Int(d[o + 1]) : 0 }
        func u32(_ o: Int) -> Int { o + 4 <= d.count ? Int(d[o]) << 24 | Int(d[o + 1]) << 16 | Int(d[o + 2]) << 8 | Int(d[o + 3]) : 0 }
        let n = u16(76)
        var offsets: [Int] = []
        for i in 0..<n { offsets.append(u32(78 + i * 8)) }
        recordOffsets = offsets
        guard let r0 = offsets.first else { throw BookError.corrupted("MOBI records") }
        compression = u16(r0)
        textRecordCount = u16(r0 + 8)
        if u16(r0 + 12) != 0 { throw BookError.unsupported(String(localized: "DRM-protected book")) }
        let isMobi = r0 + 20 <= d.count && d.subdata(in: (r0 + 16)..<(r0 + 20)) == Data("MOBI".utf8)
        if isMobi {
            let headerLen = u32(r0 + 20)
            encodingUTF8 = u32(r0 + 28) == 65001
            firstImageIndex = u32(r0 + 108)
            extraFlags = headerLen >= 0xE4 ? u16(r0 + 0xF2) : 0
            let nameOff = u32(r0 + 84), nameLen = u32(r0 + 88)
            if nameLen > 0, r0 + nameOff + nameLen <= d.count {
                title = String(data: d.subdata(in: (r0 + nameOff)..<(r0 + nameOff + nameLen)), encoding: encodingUTF8 ? .utf8 : .windowsCP1252)
            } else { title = nil }
            if u32(r0 + 128) & 0x40 != 0 {
                var p = r0 + 16 + headerLen
                if p + 12 <= d.count, d.subdata(in: p..<(p + 4)) == Data("EXTH".utf8) {
                    let count = u32(p + 8)
                    p += 12
                    for _ in 0..<count {
                        let type = u32(p), len = u32(p + 4)
                        guard len >= 8, p + len <= d.count else { break }
                        exth[type, default: []].append(d.subdata(in: (p + 8)..<(p + len)))
                        p += len
                    }
                }
            }
        } else {
            encodingUTF8 = false
            firstImageIndex = 0
            extraFlags = 0
            title = nil
        }
    }

    func record(_ i: Int) -> Data? {
        guard i >= 0, i < recordOffsets.count else { return nil }
        let start = recordOffsets[i]
        let end = i + 1 < recordOffsets.count ? recordOffsets[i + 1] : data.count
        guard start < end, end <= data.count else { return nil }
        return data.subdata(in: start..<end)
    }

    func exthString(_ type: Int) -> String? {
        guard let v = exth[type]?.first else { return nil }
        return String(data: v, encoding: .utf8) ?? String(data: v, encoding: .windowsCP1252)
    }

    private func trailingSize(_ rec: [UInt8]) -> Int {
        var size = rec.count
        var num = 0
        var flags = extraFlags >> 1
        while flags != 0 {
            if flags & 1 != 0 {
                var bitpos = 0, result = 0, s = size - num
                while s > 0 {
                    let v = Int(rec[s - 1])
                    result |= (v & 0x7F) << bitpos
                    bitpos += 7
                    s -= 1
                    if v & 0x80 != 0 || bitpos >= 28 { break }
                }
                num += result
            }
            flags >>= 1
        }
        if extraFlags & 1 != 0, size - num - 1 >= 0 {
            num += Int(rec[size - num - 1] & 0x3) + 1
        }
        size = max(0, num)
        return size
    }

    static func palmDOCDecompress(_ input: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(input.count * 2)
        var i = 0
        while i < input.count {
            let c = input[i]; i += 1
            switch c {
            case 1...8:
                let end = min(input.count, i + Int(c))
                out.append(contentsOf: input[i..<end]); i = end
            case 0, 9...0x7F:
                out.append(c)
            case 0x80...0xBF:
                guard i < input.count else { break }
                let pair = Int(c) << 8 | Int(input[i]); i += 1
                let dist = (pair >> 3) & 0x7FF
                let len = (pair & 7) + 3
                if dist > 0, dist <= out.count {
                    for _ in 0..<len { out.append(out[out.count - dist]) }
                }
            default:
                out.append(0x20); out.append(c ^ 0x80)
            }
        }
        return out
    }

    func text() throws -> String {
        decode(try Self.insertingFileposAnchors(textBytes()))
    }

    func decode(_ bytes: [UInt8]) -> String {
        let data = Data(bytes)
        return encodingUTF8 ? String(decoding: data, as: UTF8.self) : (String(data: data, encoding: .windowsCP1252) ?? "")
    }

    /// Kindle links (`filepos=123`) point at byte offsets in the text. Put an `<a id="fp123">`
    /// at each target so the links (and the book's own table of contents) work.
    static func insertingFileposAnchors(_ bytes: [UInt8]) -> [UInt8] {
        let latin = String(decoding: bytes, as: Unicode.ASCII.self) // offsets stay 1:1 with bytes
        guard let re = try? NSRegularExpression(pattern: "filepos=[\"']?0*([0-9]+)", options: .caseInsensitive) else { return bytes }
        let ns = latin as NSString
        var targets = Set<Int>()
        for m in re.matches(in: latin, range: NSRange(location: 0, length: ns.length)) {
            if let n = Int(ns.substring(with: m.range(at: 1))), n < bytes.count { targets.insert(n) }
        }
        guard !targets.isEmpty else { return bytes }
        var out = bytes
        for pos in targets.sorted(by: >) {
            // Never insert inside a tag: step back to the tag's start.
            var p = pos
            var i = pos - 1
            while i >= 0 && i > pos - 4000 {
                if bytes[i] == UInt8(ascii: ">") { break }
                if bytes[i] == UInt8(ascii: "<") { p = i; break }
                i -= 1
            }
            out.insert(contentsOf: Array("<a id=\"fp\(pos)\"></a>".utf8), at: p)
        }
        return out
    }

    func textBytes() throws -> [UInt8] {
        guard compression == 1 || compression == 2 else {
            throw BookError.unsupported(String(localized: "HUFF/CDIC-compressed Kindle book"))
        }
        var bytes: [UInt8] = []
        for i in 1...max(1, textRecordCount) {
            guard let rec = record(i) else { break }
            var arr = [UInt8](rec)
            let trail = trailingSize(arr)
            if trail > 0, trail <= arr.count { arr.removeLast(trail) }
            bytes += compression == 2 ? Self.palmDOCDecompress(arr) : arr
        }
        return bytes
    }
}

nonisolated enum MOBIBook {
    static func metadata(file: URL) throws -> BookMetadata {
        let mobi = try MOBIFile(url: file)
        var m = BookMetadata()
        m.title = mobi.exthString(503) ?? mobi.title
        m.author = mobi.exth[100]?.compactMap { String(data: $0, encoding: .utf8) }.joined(separator: ", ")
        m.language = mobi.exthString(524)
        m.summary = mobi.exthString(103).map { HTMLText.plainText(fromHTML: "<body>" + $0) }
        if let coverOff = mobi.exth[201]?.first, coverOff.count == 4 {
            let off = coverOff.reduce(0) { $0 << 8 | Int($1) }
            if let img = mobi.record(mobi.firstImageIndex + off) { m.cover = ImageUtil.coverData(from: img) }
        }
        return m
    }

    static func build(file: URL, into dir: URL) throws -> WebBook {
        let out = dir.appending(path: "mobi")
        let htmlURL = out.appending(path: "book.html")
        var toc: [TOCEntry] = []
        let mobi = try MOBIFile(url: file)
        var html = try mobi.text()
        // Images: <img recindex="00001">
        if let regex = try? NSRegularExpression(pattern: "recindex=[\"']?0*([0-9]+)[\"']?", options: .caseInsensitive) {
            let ns = html as NSString
            var result = ""
            var last = 0
            for m in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let idx = Int(ns.substring(with: m.range(at: 1))) ?? 1
                result += "src=\"img/\(idx).jpg\""
                last = m.range.location + m.range.length
            }
            result += ns.substring(from: last)
            html = result
        }
        // KF8 images: src="kindle:embed:000A?mime=image/jpg" (base-32 resource number, 1-based).
        if let regex = try? NSRegularExpression(pattern: "kindle:embed:([0-9A-Va-v]{4})(\\?[^\"')\\s]*)?") {
            let ns = html as NSString
            var result = ""
            var last = 0
            for m in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let idx = Int(ns.substring(with: m.range(at: 1)), radix: 32) ?? 1
                result += "img/\(idx).jpg"
                last = m.range.location + m.range.length
            }
            result += ns.substring(from: last)
            html = result
        }
        // KF8 "flows" (usually an SVG page wrapping the cover) aren't extracted; show the cover image instead.
        var coverSrc: String?
        if let off = mobi.exth[201]?.first, off.count == 4 {
            coverSrc = "img/\(off.reduce(0) { $0 << 8 | Int($1) } + 1).jpg"
        }
        html = html.replacingOccurrences(of: "<img[^>]*kindle:flow:[^>]*>",
                                         with: coverSrc.map { "<img class=\"lk-cover\" src=\"\($0)\"/>" } ?? "",
                                         options: [.regularExpression, .caseInsensitive])
        html = html.replacingOccurrences(of: "<mbp:pagebreak\\s*/?>", with: "<div class=\"lk-pb\"></div>", options: [.regularExpression, .caseInsensitive])
        // filepos anchors → ids
        html = html.replacingOccurrences(of: "filepos=[\"']?0*([0-9]+)[\"']?", with: "href=\"#fp$1\"", options: [.regularExpression, .caseInsensitive])
        let (anchored, headings) = HTMLText.anchorHeadings(html, chapter: 0)
        toc = headings
        if toc.count < 3 {
            // Older Kindle books mark chapters with <font size> rather than headings; use the
            // book's own contents page (its filepos links), in reading order.
            if let re = try? NSRegularExpression(pattern: "<a[^>]*href=\"#fp([0-9]+)\"[^>]*>([\\s\\S]{1,400}?)</a>", options: .caseInsensitive) {
                let ns = html as NSString
                var seen = Set<Int>()
                var links: [(pos: Int, title: String)] = []
                for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                    guard let pos = Int(ns.substring(with: m.range(at: 1))), !seen.contains(pos) else { continue }
                    let title = HTMLText.plainText(fromHTML: "<body>" + ns.substring(with: m.range(at: 2)))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty else { continue }
                    seen.insert(pos)
                    links.append((pos, title))
                }
                if links.count >= 3 {
                    toc = links.sorted { $0.pos < $1.pos }.map {
                        TOCEntry(title: String($0.title.prefix(140)), level: 0, locator: Locator(chapter: 0, anchor: "fp\($0.pos)"))
                    }
                }
            }
        }
        if !BookLoader.isReady(out) {
            let imgDir = out.appending(path: "img")
            try FileManager.default.createDirectory(at: imgDir, withIntermediateDirectories: true)
            if mobi.firstImageIndex > 0 {
                var i = 1
                while let rec = mobi.record(mobi.firstImageIndex + i - 1), i < 2000 {
                    if rec.starts(with: [0xFF, 0xD8]) || rec.starts(with: [0x89, 0x50]) || rec.starts(with: [0x47, 0x49]) {
                        try? rec.write(to: imgDir.appending(path: "\(i).jpg"))
                    }
                    i += 1
                }
            }
            let doc = anchored.lowercased().contains("<html") ? anchored
                : HTMLText.document(title: mobi.title ?? "Book", body: anchored)
            try BookLoader.htmlData(doc).write(to: htmlURL)
            BookLoader.markReady(out)
        }
        let lang = mobi.exthString(524)
        return WebBook(root: out, chapters: [WebChapter(url: htmlURL, title: nil, weight: max(1, html.utf8.count))],
                       toc: toc, language: lang, rtl: false)
    }
}
