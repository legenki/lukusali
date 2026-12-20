import Foundation
import CLibArchive

/// Streaming reads of RAR (4 and 5), 7z, tar and ZIP through the system libarchive.
/// Archives such as solid RARs can't be read at random, so callers walk the entries in order.
nonisolated enum LibArchive {
    struct Entry: Sendable { let path: String; let size: Int64 }

    /// Walks every regular file. `body` returns true to receive that entry's data.
    static func walk(_ url: URL, _ body: (Entry) -> Bool, data: (Entry, Data) throws -> Void) throws {
        guard let a = archive_read_new() else { throw BookError.unreadable("libarchive") }
        defer { archive_read_free(a) }
        archive_read_support_filter_all(a)
        archive_read_support_format_all(a)
        guard archive_read_open_filename(a, url.path, 1 << 16) == LK_ARCHIVE_OK else {
            throw BookError.unreadable(message(a))
        }
        var entryPtr: OpaquePointer?
        while true {
            let r = archive_read_next_header(a, &entryPtr)
            if r == LK_ARCHIVE_EOF { break }
            if r < LK_ARCHIVE_WARN { throw BookError.corrupted(message(a)) }
            guard let e = entryPtr, archive_entry_filetype(e) == mode_t(LK_AE_IFREG) else { continue }
            let path = (archive_entry_pathname_utf8(e) ?? archive_entry_pathname(e)).map { String(cString: $0) } ?? ""
            let entry = Entry(path: path, size: archive_entry_size(e))
            guard body(entry) else { archive_read_data_skip(a); continue }
            var out = Data()
            if entry.size > 0 { out.reserveCapacity(Int(entry.size)) }
            var buf = [UInt8](repeating: 0, count: 1 << 16)
            while true {
                let n = buf.withUnsafeMutableBytes { archive_read_data(a, $0.baseAddress, $0.count) }
                if n == 0 { break }
                if n < 0 { throw BookError.corrupted(message(a)) }
                out.append(contentsOf: buf[0..<n])
            }
            try data(entry, out)
        }
    }

    static func paths(_ url: URL) throws -> [String] {
        var out: [String] = []
        try walk(url, { out.append($0.path); return false }, data: { _, _ in })
        return out
    }

    static func data(_ url: URL, path: String) throws -> Data? {
        var found: Data?
        try walk(url, { found == nil && $0.path == path }, data: { _, d in found = d })
        return found
    }

    private static func message(_ a: OpaquePointer) -> String {
        archive_error_string(a).map { String(cString: $0) } ?? String(localized: "unknown archive error")
    }
}

/// Comic page images, in reading order.
nonisolated enum ComicPages {
    static func isPage(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return BookFiles.imageExtensions.contains((path as NSString).pathExtension.lowercased())
            && !path.hasPrefix("__MACOSX") && !name.hasPrefix(".")
    }

    static func ordered(_ paths: [String]) -> [String] {
        paths.filter(isPage).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Unpacks the pages of a RAR/7z/tar comic into `dir` once, as 0000.ext, 0001.ext… in reading order.
    static func unpack(_ url: URL, into dir: URL) throws -> [URL] {
        let manifest = dir.appending(path: "pages.txt")
        if BookLoader.isReady(dir), let list = try? String(contentsOf: manifest, encoding: .utf8) {
            return list.split(separator: "\n").map { dir.appending(path: String($0)) }
        }
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var written: [(path: String, file: String)] = []
        try LibArchive.walk(url, { isPage($0.path) }, data: { e, d in
            let file = "tmp\(written.count).\((e.path as NSString).pathExtension.lowercased())"
            try d.write(to: dir.appending(path: file))
            written.append((e.path, file))
        })
        guard !written.isEmpty else { throw BookError.corrupted(String(localized: "no images")) }
        let sorted = written.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        var names: [String] = []
        for (i, w) in sorted.enumerated() {
            let name = String(format: "%04d.%@", i, (w.file as NSString).pathExtension)
            try FileManager.default.moveItem(at: dir.appending(path: w.file), to: dir.appending(path: name))
            names.append(name)
        }
        try names.joined(separator: "\n").write(to: manifest, atomically: true, encoding: .utf8)
        BookLoader.markReady(dir)
        return names.map { dir.appending(path: $0) }
    }

    /// The first page of any comic archive, for the library cover.
    static func firstPageData(_ url: URL) -> Data? {
        if let zip = try? ZipArchive(url: url),
           let first = ordered(zip.entries.filter { !$0.isDirectory }.map(\.path)).first,
           let entry = zip.entries.first(where: { $0.path == first }) {
            return try? zip.data(for: entry)
        }
        guard let paths = try? LibArchive.paths(url), let first = ordered(paths).first else { return nil }
        return try? LibArchive.data(url, path: first)
    }
}
