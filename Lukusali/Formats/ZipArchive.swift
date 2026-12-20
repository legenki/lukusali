import Foundation
import Compression

nonisolated enum BookError: LocalizedError {
    case unreadable(String)
    case unsupported(String)
    case corrupted(String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let s): String(localized: "Can't read the file: \(s)")
        case .unsupported(let s): String(localized: "Unsupported: \(s)")
        case .corrupted(let s): String(localized: "Damaged file: \(s)")
        }
    }
}

nonisolated struct ZipEntry: Sendable, Hashable {
    let path: String
    let method: UInt16
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int
    var isDirectory: Bool { path.hasSuffix("/") }
}

/// Minimal read-only ZIP reader (stored + deflate) built on the Compression framework.
nonisolated final class ZipArchive: @unchecked Sendable {
    let data: Data
    private(set) var entries: [ZipEntry] = []
    private var index: [String: ZipEntry] = [:]
    private var lowerIndex: [String: ZipEntry] = [:]

    convenience init(url: URL) throws {
        let data: Data
        do { data = try Data(contentsOf: url, options: .alwaysMapped) } catch {
            throw BookError.unreadable(url.lastPathComponent)
        }
        try self.init(data: data)
    }

    init(data: Data) throws {
        self.data = data.startIndex == 0 ? data : Data(data)
        try parse()
    }

    private func u16(_ o: Int) -> Int {
        guard o + 2 <= data.count else { return 0 }
        return Int(data[o]) | Int(data[o + 1]) << 8
    }

    private func u32(_ o: Int) -> Int {
        guard o + 4 <= data.count else { return 0 }
        return Int(data[o]) | Int(data[o + 1]) << 8 | Int(data[o + 2]) << 16 | Int(data[o + 3]) << 24
    }

    private func parse() throws {
        let count = data.count
        guard count >= 22 else { throw BookError.corrupted("zip") }
        var eocd = -1
        var i = count - 22
        let limit = max(0, count - 22 - 65_535)
        while i >= limit {
            if data[i] == 0x50, data[i + 1] == 0x4B, data[i + 2] == 0x05, data[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw BookError.corrupted("zip directory not found") }
        let total = u16(eocd + 10)
        var p = u32(eocd + 16)
        var result: [ZipEntry] = []
        result.reserveCapacity(total)
        for _ in 0..<total {
            guard p + 46 <= count, u32(p) == 0x02014B50 else { break }
            let method = UInt16(u16(p + 10))
            let comp = u32(p + 20)
            let uncomp = u32(p + 24)
            let nameLen = u16(p + 28)
            let extraLen = u16(p + 30)
            let commentLen = u16(p + 32)
            let local = u32(p + 42)
            let nameData = data.subdata(in: (p + 46)..<min(count, p + 46 + nameLen))
            let name = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: .isoLatin1) ?? ""
            result.append(ZipEntry(path: name, method: method, compressedSize: comp,
                                   uncompressedSize: uncomp, localHeaderOffset: local))
            p += 46 + nameLen + extraLen + commentLen
        }
        entries = result
        for e in result {
            index[e.path] = e
            lowerIndex[e.path.lowercased()] = e
        }
    }

    func entry(_ path: String) -> ZipEntry? {
        index[path] ?? lowerIndex[path.lowercased()]
    }

    func data(for path: String) throws -> Data {
        guard let e = entry(path) else { throw BookError.corrupted("missing \(path)") }
        return try data(for: e)
    }

    func data(for e: ZipEntry) throws -> Data {
        let lh = e.localHeaderOffset
        guard u32(lh) == 0x04034B50 else { throw BookError.corrupted("bad header \(e.path)") }
        let start = lh + 30 + u16(lh + 26) + u16(lh + 28)
        let end = start + e.compressedSize
        guard end <= data.count else { throw BookError.corrupted("truncated \(e.path)") }
        let raw = data.subdata(in: start..<end)
        switch e.method {
        case 0:
            return raw
        case 8:
            return try Self.inflate(raw, expected: e.uncompressedSize)
        default:
            throw BookError.unsupported("zip compression method \(e.method)")
        }
    }

    static func inflate(_ raw: Data, expected: Int) throws -> Data {
        if expected == 0 { return Data() }
        var capacity = max(expected, raw.count * 4, 64)
        for _ in 0..<4 {
            var out = Data(count: capacity)
            let written = out.withUnsafeMutableBytes { dst -> Int in
                raw.withUnsafeBytes { src -> Int in
                    guard let d = dst.bindMemory(to: UInt8.self).baseAddress,
                          let s = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(d, capacity, s, raw.count, nil, COMPRESSION_ZLIB)
                }
            }
            if written > 0 && (written < capacity || written == expected) {
                out.count = written
                return out
            }
            capacity *= 2
        }
        throw BookError.corrupted("deflate")
    }

    /// Extracts every entry under `directory`.
    func extractAll(to directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        for e in entries where !e.isDirectory {
            let safe = ZipPath.normalize(e.path)
            guard !safe.isEmpty, !safe.hasPrefix("../") else { continue }
            let dst = directory.appending(path: safe)
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            let bytes = try data(for: e)
            try bytes.write(to: dst)
        }
    }
}

nonisolated enum ZipPath {
    /// Normalizes `a/b/../c` style paths.
    static func normalize(_ path: String) -> String {
        var parts: [String] = []
        for comp in path.split(separator: "/", omittingEmptySubsequences: true) {
            if comp == "." { continue }
            if comp == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
            parts.append(String(comp))
        }
        return parts.joined(separator: "/")
    }

    static func directory(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    /// Resolves an href relative to a base directory inside an archive. Fragments are dropped.
    static func resolve(base: String, href: String) -> String {
        var h = href
        if let hash = h.firstIndex(of: "#") { h = String(h[..<hash]) }
        h = h.removingPercentEncoding ?? h
        if h.hasPrefix("/") { return normalize(h) }
        return normalize(base.isEmpty ? h : base + "/" + h)
    }

    static func fragment(of href: String) -> String? {
        guard let hash = href.firstIndex(of: "#") else { return nil }
        let f = String(href[href.index(after: hash)...])
        return f.isEmpty ? nil : f
    }
}
