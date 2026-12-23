import Foundation
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import CryptoKit
#if os(iOS)
import UIKit
typealias PlatformImage = UIImage
#else
import AppKit
typealias PlatformImage = NSImage
#endif

nonisolated enum ImageUtil {
    /// Decodes and downsamples image data with ImageIO.
    static func cgImage(from data: Data, maxPixel: Int = 600) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    static func jpegData(_ image: CGImage, quality: Double = 0.82) -> Data? {
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dst) else { return nil }
        return out as Data
    }

    /// Produces a small JPEG cover from arbitrary image data.
    static func coverData(from data: Data) -> Data? {
        guard let img = cgImage(from: data, maxPixel: 600) else { return nil }
        return jpegData(img)
    }

    static func cgImage(_ image: PlatformImage) -> CGImage? {
        #if os(iOS)
        return image.cgImage
        #else
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
    }
}

/// In-memory cache of decoded cover thumbnails.
final class CoverCache {
    static let shared = CoverCache()
    private let cache = NSCache<NSString, CGImageBox>()

    final class CGImageBox { let image: CGImage; init(_ i: CGImage) { image = i } }

    func image(for key: String, data: Data?) -> CGImage? {
        if let hit = cache.object(forKey: key as NSString) { return hit.image }
        guard let data, let img = ImageUtil.cgImage(from: data, maxPixel: 600) else { return nil }
        cache.setObject(CGImageBox(img), forKey: key as NSString)
        return img
    }

    func invalidate(_ key: String) { cache.removeObject(forKey: key as NSString) }
}

nonisolated enum Hashing {
    static func short(_ string: String) -> String {
        let digest = SHA256.hash(data: Data(string.utf8))
        return digest.prefix(10).map { String(format: "%02x", $0) }.joined()
    }
}

nonisolated enum Formatters {
    static func fileSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    /// "1 book", "2 books".
    static func count(_ n: Int, _ noun: String) -> String {
        "\(n) \(noun)\(n == 1 ? "" : "s")"
    }
}

enum PlatformActions {
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }

    static func setIdleTimerDisabled(_ disabled: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = disabled
        #endif
    }

    static func revealInFinder(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        #endif
    }

    static func lookUpURL(_ term: String) -> URL? {
        let q = term.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? term
        return URL(string: "dict://\(q)")
    }

    static func wikipediaURL(_ term: String, language: String?) -> URL? {
        let lang = (language?.prefix(2)).map(String.init) ?? (Locale.current.language.languageCode?.identifier ?? "en")
        let q = term.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? term
        return URL(string: "https://\(lang).wikipedia.org/wiki/\(q)")
    }

    static func webSearchURL(_ term: String) -> URL? {
        let q = term.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? term
        return URL(string: "https://duckduckgo.com/?q=\(q)")
    }
}

extension Image {
    init(platformImage: PlatformImage) {
        #if os(iOS)
        self.init(uiImage: platformImage)
        #else
        self.init(nsImage: platformImage)
        #endif
    }
}

extension View {
    @ViewBuilder
    func inlineNavigationTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
