import Foundation

nonisolated struct EPUBPackage: Sendable {
    var title: String?
    var author: String?
    var language: String?
    var series: String?
    var summary: String?
    var spine: [String] = []
    var tocRaw: [(title: String, level: Int, path: String, fragment: String?)] = []
    var coverPath: String?
    var rtl = false
}

nonisolated enum EPUBBook {
    static func package(_ zip: ZipArchive) throws -> EPUBPackage {
        guard let containerData = try? zip.data(for: "META-INF/container.xml"),
              let container = XMLTreeParser.parse(containerData),
              let rootfile = container.first("rootfile")?.attr("full-path") else {
            throw BookError.corrupted("EPUB container")
        }
        let opfPath = ZipPath.normalize(rootfile)
        guard let opf = XMLTreeParser.parse(try zip.data(for: opfPath)) else { throw BookError.corrupted("OPF") }
        let base = ZipPath.directory(of: opfPath)
        var pkg = EPUBPackage()

        let metadata = opf.first("metadata")
        pkg.title = metadata?.first("title")?.trimmedText
        pkg.author = metadata?.all("creator").map(\.trimmedText).filter { !$0.isEmpty }.joined(separator: ", ")
        pkg.language = metadata?.first("language")?.trimmedText
        if let d = metadata?.first("description")?.trimmedText, !d.isEmpty {
            pkg.summary = HTMLText.plainText(fromHTML: "<body>" + HTMLText.decodeEntities(d))
        }
        var coverID: String?
        for meta in metadata?.all("meta") ?? [] {
            if meta.attr("name") == "cover" { coverID = meta.attr("content") }
            if meta.attr("name") == "calibre:series" { pkg.series = meta.attr("content") }
            if meta.attr("property") == "belongs-to-collection" { pkg.series = meta.trimmedText }
        }

        var manifest: [String: (href: String, type: String, props: String)] = [:]
        for item in opf.first("manifest")?.children("item") ?? [] {
            guard let id = item.attr("id"), let href = item.attr("href") else { continue }
            manifest[id] = (ZipPath.resolve(base: base, href: href), item.attr("media-type") ?? "", item.attr("properties") ?? "")
        }

        if let cid = coverID, let c = manifest[cid], c.type.hasPrefix("image") { pkg.coverPath = c.href }
        if pkg.coverPath == nil {
            pkg.coverPath = manifest.values.first { $0.props.contains("cover-image") }?.href
        }
        if pkg.coverPath == nil {
            pkg.coverPath = manifest.first { $0.key.lowercased().contains("cover") && $0.value.type.hasPrefix("image") }?.value.href
        }

        let spineNode = opf.first("spine")
        pkg.rtl = spineNode?.attr("page-progression-direction") == "rtl"
        for ref in spineNode?.children("itemref") ?? [] {
            guard let idref = ref.attr("idref"), let item = manifest[idref] else { continue }
            if ref.attr("linear") == "no" && !pkg.spine.isEmpty { continue }
            pkg.spine.append(item.href)
        }

        // EPUB 3 navigation document
        if let nav = manifest.values.first(where: { $0.props.split(separator: " ").contains("nav") }),
           let navData = try? zip.data(for: nav.href),
           let navRoot = XMLTreeParser.parse(navData, htmlEntities: true) {
            let navBase = ZipPath.directory(of: nav.href)
            let tocNav = navRoot.all("nav").first { ($0.attr("epub:type") ?? $0.attr("type") ?? "").contains("toc") }
                ?? navRoot.first("nav")
            if let list = tocNav?.first("ol") {
                walkNavList(list, level: 0, base: navBase, into: &pkg.tocRaw)
            }
        }
        // EPUB 2 NCX
        if pkg.tocRaw.isEmpty,
           let ncxID = spineNode?.attr("toc"), let ncx = manifest[ncxID] ?? manifest.values.first(where: { $0.type.contains("dtbncx") }),
           let ncxData = try? zip.data(for: ncx.href), let ncxRoot = XMLTreeParser.parse(ncxData, htmlEntities: true),
           let navMap = ncxRoot.first("navMap") {
            let ncxBase = ZipPath.directory(of: ncx.href)
            walkNavPoints(navMap, level: 0, base: ncxBase, into: &pkg.tocRaw)
        }
        return pkg
    }

    private static func walkNavList(_ ol: XNode, level: Int, base: String, into toc: inout [(title: String, level: Int, path: String, fragment: String?)]) {
        for li in ol.children("li") {
            if let a = li.child("a") ?? li.child("span"), let href = a.attr("href") {
                let title = a.trimmedText
                if !title.isEmpty {
                    toc.append((title, level, ZipPath.resolve(base: base, href: href), ZipPath.fragment(of: href)))
                }
            }
            if let sub = li.child("ol") { walkNavList(sub, level: level + 1, base: base, into: &toc) }
        }
    }

    private static func walkNavPoints(_ node: XNode, level: Int, base: String, into toc: inout [(title: String, level: Int, path: String, fragment: String?)]) {
        for np in node.children("navPoint") {
            let title = np.child("navLabel")?.trimmedText ?? ""
            if let src = np.child("content")?.attr("src"), !title.isEmpty {
                toc.append((title, level, ZipPath.resolve(base: base, href: src), ZipPath.fragment(of: src)))
            }
            walkNavPoints(np, level: level + 1, base: base, into: &toc)
        }
    }

    static func metadata(file: URL) throws -> BookMetadata {
        let zip = try ZipArchive(url: file)
        let pkg = try package(zip)
        var m = BookMetadata(title: pkg.title, author: pkg.author, language: pkg.language, series: pkg.series, summary: pkg.summary)
        if let cp = pkg.coverPath, let data = try? zip.data(for: cp) {
            m.cover = ImageUtil.coverData(from: data)
        }
        return m
    }

    static func build(file: URL, into dir: URL) throws -> WebBook {
        let zip = try ZipArchive(url: file)
        let pkg = try package(zip)
        guard !pkg.spine.isEmpty else { throw BookError.corrupted("empty spine") }
        let root = dir.appending(path: "epub")
        if !BookLoader.isReady(root) {
            try? FileManager.default.removeItem(at: root)
            try zip.extractAll(to: root)
            BookLoader.markReady(root)
        }
        var chapterIndex: [String: Int] = [:]
        var chapters: [WebChapter] = []
        for (i, path) in pkg.spine.enumerated() {
            chapterIndex[path.lowercased()] = i
            let size = zip.entry(path)?.uncompressedSize ?? 1
            chapters.append(WebChapter(url: root.appending(path: path), title: nil, weight: max(1, size)))
        }
        var toc: [TOCEntry] = []
        for item in pkg.tocRaw {
            guard let idx = chapterIndex[item.path.lowercased()] else { continue }
            toc.append(TOCEntry(title: item.title, level: item.level, locator: Locator(chapter: idx, anchor: item.fragment)))
        }
        let rtlLang = ["ar", "he", "fa", "ur", "yi"].contains(String((pkg.language ?? "").prefix(2)))
        return WebBook(root: root, chapters: chapters, toc: toc, language: pkg.language, rtl: pkg.rtl || rtlLang)
    }
}
