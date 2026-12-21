import PDFKit

/// Page cleanup for one PDF document, read by its pages on PDFKit's drawing threads.
nonisolated final class PDFCleanupState: @unchecked Sendable {
    private let lock = NSLock()
    private var current = PageCleanupSettings.off
    private var version = 0
    /// Cleaned page bitmaps by page, box, scale and settings version. NSCache is thread-safe and
    /// also lets go of entries when the system is short of memory.
    let images = NSCache<NSString, CleanedImageBox>()

    /// Thumbnails and other small renders, kept apart so they never push out page-sized bitmaps.
    let smallImages = NSCache<NSString, CleanedImageBox>()

    init() {
        #if os(iOS)
        images.totalCostLimit = 96 * 1024 * 1024
        #else
        images.totalCostLimit = 160 * 1024 * 1024
        #endif
        smallImages.countLimit = 64
        smallImages.totalCostLimit = 16 * 1024 * 1024
    }

    var snapshot: (settings: PageCleanupSettings, version: Int) { lock.withLock { (current, version) } }

    func set(_ settings: PageCleanupSettings) {
        lock.withLock { current = settings; version += 1 }
        images.removeAllObjects()
        smallImages.removeAllObjects()
    }

    private static let registryLock = NSLock()
    nonisolated(unsafe) private static let registry = NSMapTable<PDFDocument, PDFCleanupState>.weakToStrongObjects()

    static func state(for document: PDFDocument) -> PDFCleanupState? { registryLock.withLock { registry.object(forKey: document) } }
    static func register(_ state: PDFCleanupState, for document: PDFDocument) { registryLock.withLock { registry.setObject(state, forKey: document) } }
}

nonisolated final class CleanedImageBox: @unchecked Sendable {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}

/// Tells PDFKit to make every page a `CleanPDFPage`. Must be the document's delegate before any page is read.
nonisolated final class CleanPageFactory: NSObject, PDFDocumentDelegate, @unchecked Sendable {
    static let shared = CleanPageFactory()
    func classForPage() -> AnyClass { CleanPDFPage.self }
}

/// A PDF page that, while cleanup is on, draws a cleaned bitmap of its content and then its annotations.
/// Text, selection, search and links still come from the real page; only the picture changes.
nonisolated final class CleanPDFPage: PDFPage, @unchecked Sendable {
    /// Longest side of a cleaned bitmap, in pixels.
    private static let maxPixels: CGFloat = 4096
    /// One render of this page at a time; tiles of the same page wait and then use the cached bitmap.
    private let renderLock = NSLock()
    /// Small renders (thumbnails) use their own lock so the main thread never waits behind a large render.
    private static let smallLock = NSLock()

    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        guard let document, let state = PDFCleanupState.state(for: document) else {
            return super.draw(with: box, to: context)
        }
        let (settings, version) = state.snapshot
        guard settings.isActive,
              let image = cleanedImage(box: box, scale: Self.scale(of: context), settings: settings,
                                       version: version, state: state) else {
            return super.draw(with: box, to: context)
        }
        // The context arrives relative to the box's lower-left corner, before rotation; `transform`
        // maps page space onto it exactly as `super.draw` does (checked for crop boxes away from 0,0
        // and for all four rotations).
        context.saveGState()
        transform(context, for: box)
        context.interpolationQuality = .high
        context.draw(image, in: bounds(for: box))
        context.restoreGState()
        // Annotations (highlights, links, form fields) are drawn on top uncleaned, as `super.draw` would.
        // `PDFAnnotation.draw(with:in:)` applies the box origin and rotation itself.
        if displaysAnnotations {
            for annotation in annotations where annotation.shouldDisplay {
                annotation.draw(with: box, in: context)
            }
        }
    }

    /// Pixels per page point in this context, rounded up to a power of two so tiles and nearby zoom
    /// levels share one bitmap.
    private static func scale(of context: CGContext) -> CGFloat {
        let t = context.ctm
        let raw = max(hypot(t.a, t.b), hypot(t.c, t.d), 0.25)
        return pow(2, ceil(log2(raw)))
    }

    /// The page content (without annotations) in page space, cleaned, covering `bounds(for: box)`.
    private func cleanedImage(box: PDFDisplayBox, scale: CGFloat, settings: PageCleanupSettings, version: Int,
                              state: PDFCleanupState) -> CGImage? {
        let bounds = self.bounds(for: box)
        guard bounds.width > 0, bounds.height > 0, let pageRef else { return nil }
        let s = min(scale, Self.maxPixels / max(bounds.width, bounds.height))
        let key = "\(UInt(bitPattern: ObjectIdentifier(self).hashValue))-\(box.rawValue)-\(s)-\(version)" as NSString
        let small = max(bounds.width, bounds.height) * s < 512
        let cache = small ? state.smallImages : state.images
        if let hit = cache.object(forKey: key) { return hit.image }
        let lock = small ? Self.smallLock : renderLock
        return lock.withLock { () -> CGImage? in
            if let hit = cache.object(forKey: key) { return hit.image }
            let w = max(1, Int((bounds.width * s).rounded(.up))), h = max(1, Int((bounds.height * s).rounded(.up)))
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.interpolationQuality = .high
            ctx.scaleBy(x: CGFloat(w) / bounds.width, y: CGFloat(h) / bounds.height)
            ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
            ctx.clip(to: bounds)
            // Core Graphics draws only the content stream, not annotations, so highlight colours
            // keep their colour when they are drawn on top afterwards.
            ctx.drawPDFPage(pageRef)
            guard let raw = ctx.makeImage() else { return nil }
            let cleaned = PageCleaner.clean(raw, settings)
            // A bitmap cleaned with settings that changed meanwhile is drawn once but not kept.
            if state.snapshot.version == version {
                cache.setObject(CleanedImageBox(cleaned), forKey: key, cost: cleaned.bytesPerRow * cleaned.height)
            }
            return cleaned
        }
    }
}
