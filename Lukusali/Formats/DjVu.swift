import Foundation
import CoreGraphics
import CDjVu
import Synchronization

/// A DjVu document opened through DjVuLibre's ddjvuapi. All calls into the library go
/// through `lock`: each document owns its context and decoding is driven by pumping
/// its message queue, which must not happen from two threads at once.
nonisolated final class DjVuDocument: PageSource, @unchecked Sendable {
    private let ctx: OpaquePointer
    private let doc: OpaquePointer
    private let lock = NSLock()
    let count: Int

    init(url: URL) throws {
        guard let ctx = ddjvu_context_create("Lukusali") else { throw BookError.unreadable("DjVu") }
        guard let doc = url.path.withCString({ ddjvu_document_create_by_filename_utf8(ctx, $0, 1) }) else {
            ddjvu_context_release(ctx)
            throw BookError.unreadable(url.lastPathComponent)
        }
        self.ctx = ctx
        self.doc = doc
        Self.wait(ctx) { Self.docStatus(doc).rawValue >= DDJVU_JOB_OK.rawValue }
        guard Self.docStatus(doc) == DDJVU_JOB_OK else {
            ddjvu_job_release(ddjvu_document_job(doc))
            ddjvu_context_release(ctx)
            throw BookError.corrupted(url.lastPathComponent)
        }
        count = Int(ddjvu_document_get_pagenum(doc))
    }

    deinit {
        ddjvu_job_release(ddjvu_document_job(doc))
        ddjvu_context_release(ctx)
    }

    // MARK: Pages

    /// Renders a page so that its longer side is at most `maxPixel`.
    func image(at index: Int, maxPixel: Int) -> CGImage? {
        guard index >= 0, index < count else { return nil }
        lock.lock(); defer { lock.unlock() }
        guard let page = ddjvu_page_create_by_pageno(doc, Int32(index)) else { return nil }
        defer { ddjvu_job_release(ddjvu_page_job(page)) }
        Self.wait(ctx) { ddjvu_job_status(ddjvu_page_job(page)).rawValue >= DDJVU_JOB_OK.rawValue }
        guard ddjvu_job_status(ddjvu_page_job(page)) == DDJVU_JOB_OK else { return nil }

        let pw = Int(ddjvu_page_get_width(page)), ph = Int(ddjvu_page_get_height(page))
        guard pw > 0, ph > 0 else { return nil }
        let scale = min(1, Double(maxPixel) / Double(max(pw, ph)))
        let w = max(1, Int((Double(pw) * scale).rounded())), h = max(1, Int((Double(ph) * scale).rounded()))

        guard let fmt = ddjvu_format_create(DDJVU_FORMAT_RGB24, 0, nil) else { return nil }
        defer { ddjvu_format_release(fmt) }
        ddjvu_format_set_row_order(fmt, 1)
        ddjvu_format_set_y_direction(fmt, 1)

        let rowBytes = w * 3
        var pixels = Data(repeating: 0xFF, count: rowBytes * h)
        var pageRect = ddjvu_rect_t(x: 0, y: 0, w: UInt32(w), h: UInt32(h))
        var renderRect = pageRect
        let ok = pixels.withUnsafeMutableBytes { buf in
            ddjvu_page_render(page, DDJVU_RENDER_COLOR, &pageRect, &renderRect, fmt,
                              UInt(rowBytes), buf.baseAddress?.assumingMemoryBound(to: CChar.self))
        }
        // 0 means nothing to draw (an empty page): keep it white.
        _ = ok
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: rowBytes,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: Text layer

    /// Whether the book carries an OCR text layer, judged by its first pages.
    var hasText: Bool {
        if let cached = textChecked.withLock({ $0 }) { return cached }
        let found = (0..<min(count, 6)).contains { text(at: $0) != nil }
        textChecked.withLock { $0 = found }
        return found
    }
    private let textChecked = Mutex<Bool?>(nil)

    /// The page's hidden text (OCR layer), or nil when the page has none.
    func text(at index: Int) -> String? {
        lock.lock(); defer { lock.unlock() }
        var exp: OpaquePointer?
        Self.wait(ctx) {
            exp = ddjvu_document_get_pagetext(doc, Int32(index), "line")
            return exp != Self.dummy
        }
        guard let exp, exp != Self.nilExp else { return nil }
        defer { ddjvu_miniexp_release(doc, exp) }
        var lines: [String] = []
        Self.collectText(exp, into: &lines)
        let s = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    /// Text zones look like `(line x0 y0 x1 y1 "text")` or `(page x0 y0 x1 y1 (line …) …)`.
    private static func collectText(_ exp: OpaquePointer, into out: inout [String]) {
        var item = miniexp_cdr(exp)
        var index = 0
        while miniexp_consp(item) != 0 {
            let el = miniexp_car(item)
            if index >= 4 {
                if miniexp_stringp(el) != 0, let s = miniexp_to_str(el) { out.append(String(cString: s)) }
                else if miniexp_consp(el) != 0 { collectText(el!, into: &out) }
            }
            item = miniexp_cdr(item)
            index += 1
        }
    }

    // MARK: Outline

    /// The document's bookmarks as a table of contents.
    func outline() -> [TOCEntry] {
        lock.lock(); defer { lock.unlock() }
        var exp: OpaquePointer?
        Self.wait(ctx) {
            exp = ddjvu_document_get_outline(doc)
            return exp != Self.dummy
        }
        guard let exp, exp != Self.nilExp else { return [] }
        defer { ddjvu_miniexp_release(doc, exp) }
        var out: [TOCEntry] = []
        // (bookmarks ("title" "#page" children…) …)
        var item = miniexp_cdr(exp)
        while miniexp_consp(item) != 0 {
            if let el = miniexp_car(item) { addBookmark(el, level: 0, into: &out) }
            item = miniexp_cdr(item)
        }
        return out
    }

    private func addBookmark(_ exp: OpaquePointer, level: Int, into out: inout [TOCEntry]) {
        guard miniexp_consp(exp) != 0 else { return }
        let titleExp = miniexp_car(exp), urlExp = miniexp_car(miniexp_cdr(exp))
        let title = (miniexp_stringp(titleExp) != 0 ? miniexp_to_str(titleExp).map { String(cString: $0) } : nil) ?? ""
        let url = (miniexp_stringp(urlExp) != 0 ? miniexp_to_str(urlExp).map { String(cString: $0) } : nil) ?? ""
        if let page = pageIndex(forLink: url), !title.trimmingCharacters(in: .whitespaces).isEmpty {
            out.append(TOCEntry(title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                level: level, locator: Locator(page: page)))
        }
        var child = miniexp_cdr(miniexp_cdr(exp))
        while miniexp_consp(child) != 0 {
            if let c = miniexp_car(child) { addBookmark(c, level: level + 1, into: &out) }
            child = miniexp_cdr(child)
        }
    }

    /// Links are "#12" (1-based page number) or "#name" (a page's id or file name).
    private func pageIndex(forLink link: String) -> Int? {
        guard link.hasPrefix("#") else { return nil }
        let target = String(link.dropFirst())
        if let n = Int(target) { return min(max(0, n - 1), max(0, count - 1)) }
        let files = Int(ddjvu_document_get_filenum(doc))
        for i in 0..<files {
            var info = ddjvu_fileinfo_t()
            guard ddjvu_document_get_fileinfo_imp(doc, Int32(i), &info, UInt32(MemoryLayout<ddjvu_fileinfo_t>.size)) == DDJVU_JOB_OK,
                  info.type == CChar(UInt8(ascii: "P")), info.pageno >= 0 else { continue }
            let names = [info.id, info.name, info.title].compactMap { $0.map { String(cString: $0) } }
            if names.contains(target) { return Int(info.pageno) }
        }
        return nil
    }

    // MARK: Message pump

    private static func docStatus(_ doc: OpaquePointer) -> ddjvu_status_t {
        ddjvu_job_status(ddjvu_document_job(doc))
    }

    private static var dummy: OpaquePointer? { OpaquePointer(bitPattern: 2) }
    private static var nilExp: OpaquePointer? { nil }

    /// Lets DjVuLibre make progress until `done` holds. Decoding runs on the library's own
    /// threads; it reports through the context's message queue, which we drain here.
    private static func wait(_ ctx: OpaquePointer, until done: () -> Bool) {
        drain(ctx)
        while !done() {
            ddjvu_message_wait(ctx)
            drain(ctx)
        }
    }

    private static func drain(_ ctx: OpaquePointer) {
        while ddjvu_message_peek(ctx) != nil { ddjvu_message_pop(ctx) }
    }
}

extension DjVuDocument {
    nonisolated static func metadata(file: URL) -> BookMetadata {
        var m = BookMetadata()
        if let doc = try? DjVuDocument(url: file), let cover = doc.image(at: 0, maxPixel: 600) {
            m.cover = ImageUtil.jpegData(cover)
        }
        return m
    }
}
