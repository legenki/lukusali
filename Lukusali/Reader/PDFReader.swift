import Foundation
import SwiftUI
import PDFKit

#if os(iOS)
/// Keeps the zoom range at 1×–5× of the fit scale as the view's size changes.
final class ZoomingPDFView: PDFView {
    override func layoutSubviews() {
        super.layoutSubviews()
        let fit = scaleFactorForSizeToFit
        guard fit > 0 else { return }
        minScaleFactor = fit
        maxScaleFactor = fit * 5
    }
}
#endif

@Observable
final class PDFReaderController: NSObject, ReaderEngine, PageCleanupTarget {
    let document: PDFDocument
    let url: URL
    var pageIndex = 0
    var selection: TextSelection?
    let toc: [TOCEntry]

    @ObservationIgnored var onTap: ((CGPoint) -> Void)?
    @ObservationIgnored let pdfView: PDFView
    @ObservationIgnored private var settings = ReaderSettings()
    @ObservationIgnored private var searchResults: [UUID: PDFSelection] = [:]
    @ObservationIgnored private var autoTask: Task<Void, Never>?
    @ObservationIgnored private var speechPage = 0
    @ObservationIgnored private let cleanupState = PDFCleanupState()
    /// True while the document is put back into the view to redraw cleaned pages.
    @ObservationIgnored private var reloading = false
    /// The layout the page was last fitted for.
    @ObservationIgnored private var fittedLayout: String?

    init?(url: URL) {
        guard let doc = PDFDocument(url: url) else { return nil }
        // Before anything reads a page, so PDFKit makes every page a CleanPDFPage.
        doc.delegate = CleanPageFactory.shared
        assert(doc.pageCount == 0 || doc.page(at: 0) is CleanPDFPage, "PDF pages must be CleanPDFPage")
        if doc.isLocked { return nil }
        document = doc
        self.url = url
        var entries: [TOCEntry] = []
        func walk(_ node: PDFOutline, level: Int) {
            for i in 0..<node.numberOfChildren {
                guard let child = node.child(at: i) else { continue }
                if let label = child.label, let page = child.destination?.page {
                    entries.append(TOCEntry(title: label, level: level, locator: Locator(page: doc.index(for: page))))
                }
                walk(child, level: level + 1)
            }
        }
        if let root = doc.outlineRoot { walk(root, level: 0) }
        toc = entries
        #if os(iOS)
        pdfView = ZoomingPDFView()
        #else
        pdfView = PDFView()
        #endif
        super.init()
        PDFCleanupState.register(cleanupState, for: doc)
        pdfView.document = doc
        pdfView.autoScales = true
        #if os(iOS)
        pdfView.usePageViewController(false)
        pdfView.pageShadowsEnabled = true
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        pdfView.addGestureRecognizer(tap)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        pdfView.addGestureRecognizer(doubleTap)
        tap.require(toFail: doubleTap)
        #endif
        NotificationCenter.default.addObserver(self, selector: #selector(pageChanged(_:)), name: .PDFViewPageChanged, object: pdfView)
        NotificationCenter.default.addObserver(self, selector: #selector(selectionChanged(_:)), name: .PDFViewSelectionChanged, object: pdfView)
    }

    /// Whether the page is zoomed in past the fit scale.
    var isZoomed: Bool { pdfView.scaleFactor > pdfView.scaleFactorForSizeToFit * 1.05 }

    var pageCount: Int { document.pageCount }
    var supportsTextFeatures: Bool { true }
    var locator: Locator { Locator(page: pageIndex) }
    var progress: Double { pageCount <= 1 ? 0 : Double(pageIndex) / Double(pageCount - 1) }

    var positionLabel: String {
        let label = document.page(at: pageIndex)?.label
        let base = String(localized: "Page \(pageIndex + 1) of \(pageCount)")
        if let label, label != "\(pageIndex + 1)" { return "\(base) (\(label))" }
        return base
    }

    func describe(_ locator: Locator) -> String {
        String(localized: "Page \((locator.page ?? 0) + 1)")
    }

    @objc private func pageChanged(_ n: Notification) {
        guard !reloading else { return }
        if let page = pdfView.currentPage { pageIndex = document.index(for: page) }
    }

    @objc private func selectionChanged(_ n: Notification) {
        let text = pdfView.currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        selection = text.isEmpty ? nil : TextSelection(text: text, start: -1, end: -1)
    }

    #if os(iOS)
    @objc private func handleTap(_ g: UITapGestureRecognizer) {
        let p = g.location(in: pdfView)
        if pdfView.currentSelection != nil { pdfView.clearSelection(); return }
        let n = CGPoint(x: p.x / max(1, pdfView.bounds.width), y: p.y / max(1, pdfView.bounds.height))
        onTap?(isZoomed ? CGPoint(x: 0.5, y: n.y) : n)
    }

    @objc private func handleDoubleTap(_ g: UITapGestureRecognizer) {
        let fit = pdfView.scaleFactorForSizeToFit
        guard fit > 0 else { return }
        if isZoomed {
            pdfView.autoScales = true
            return
        }
        let p = g.location(in: pdfView)
        guard let page = pdfView.page(for: p, nearest: true) else { return }
        let target = fit * 2.5
        let point = pdfView.convert(p, to: page)
        pdfView.scaleFactor = target
        let size = CGSize(width: pdfView.bounds.width / target, height: pdfView.bounds.height / target)
        pdfView.go(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), on: page)
    }
    #endif

    // MARK: Navigation

    func go(to locator: Locator) {
        guard let page = document.page(at: min(max(0, locator.page ?? 0), max(0, pageCount - 1))) else { return }
        pdfView.go(to: page)
        pageIndex = document.index(for: page)
    }

    func go(toProgress p: Double) {
        go(to: Locator(page: Int((p * Double(max(0, pageCount - 1))).rounded())))
    }

    func nextPage() {
        if settings.pdfRTL && settings.pdfHorizontal { pdfView.goToPreviousPage(nil) } else { pdfView.goToNextPage(nil) }
    }

    func previousPage() {
        if settings.pdfRTL && settings.pdfHorizontal { pdfView.goToNextPage(nil) } else { pdfView.goToPreviousPage(nil) }
    }

    func applySettings(_ s: ReaderSettings) {
        settings = s
        switch s.pdfLayout {
        case .continuous: pdfView.displayMode = .singlePageContinuous
        case .single: pdfView.displayMode = .singlePage
        case .twoUp: pdfView.displayMode = .twoUp
        case .twoUpContinuous: pdfView.displayMode = .twoUpContinuous
        }
        pdfView.displayDirection = s.pdfHorizontal ? .horizontal : .vertical
        pdfView.displaysRTL = s.pdfRTL
        pdfView.displaysAsBook = s.pdfLayout == .twoUp || s.pdfLayout == .twoUpContinuous
        pdfView.displaysPageBreaks = true
        #if os(iOS)
        pdfView.pageShadowsEnabled = s.pdfPageShadows
        pdfView.backgroundColor = s.pdfApplyTheme && s.isDark ? .white : .secondarySystemBackground
        #else
        pdfView.pageShadowsEnabled = s.pdfPageShadows
        pdfView.backgroundColor = s.pdfApplyTheme && s.isDark ? .white : .underPageBackgroundColor
        #endif
        // Fit the page only when the layout changes, so a pinch zoom survives other setting changes.
        let layout = "\(s.pdfLayout.rawValue)-\(s.pdfHorizontal)"
        if layout != fittedLayout {
            fittedLayout = layout
            pdfView.autoScales = true
        }
    }

    // MARK: Page cleanup

    func applyPageCleanup(_ settings: PageCleanupSettings) {
        guard settings != cleanupState.snapshot.settings else { return }
        cleanupState.set(settings)
        redrawPages()
    }

    /// Makes PDFView draw every page again. PDFView keeps rendered tiles and offers no public call
    /// to throw them away (`annotationsChanged(on:)` only rescans tooltips and thumbnails), so the
    /// document is put back into the view, keeping the place, zoom and search highlights.
    private func redrawPages() {
        // Nothing drawn yet: the first draw already uses the new settings.
        guard pdfView.window != nil, pdfView.document != nil else { return }
        let destination = pdfView.currentDestination
        let autoScales = pdfView.autoScales
        let scale = pdfView.scaleFactor
        let highlighted = pdfView.highlightedSelections
        reloading = true
        pdfView.document = nil
        pdfView.document = document
        if autoScales { pdfView.autoScales = true } else { pdfView.scaleFactor = scale }
        if let destination, destination.page != nil { pdfView.go(to: destination) }
        else if let page = document.page(at: pageIndex) { pdfView.go(to: page) }
        pdfView.highlightedSelections = highlighted
        reloading = false
        if let page = pdfView.currentPage { pageIndex = document.index(for: page) }
    }

    deinit { cleanupState.images.removeAllObjects() }

    // MARK: Search

    func search(_ query: String) async -> [SearchHit] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        searchResults = [:]
        let found = document.findString(q, withOptions: [.caseInsensitive, .diacriticInsensitive])
        var hits: [SearchHit] = []
        for sel in found.prefix(1000) {
            guard let page = sel.pages.first else { continue }
            let idx = document.index(for: page)
            let context = sel.copy() as! PDFSelection
            context.extendForLineBoundaries()
            let snippet = (context.string ?? q).replacingOccurrences(of: "\n", with: " ")
            var range: Range<Int>?
            if let r = snippet.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) {
                let lo = snippet.distance(from: snippet.startIndex, to: r.lowerBound)
                range = lo..<(lo + snippet.distance(from: r.lowerBound, to: r.upperBound))
            }
            let hit = SearchHit(locator: Locator(page: idx), snippet: snippet, matchRange: range,
                                label: String(localized: "Page \(idx + 1)"), ordinal: hits.count)
            searchResults[hit.id] = sel
            hits.append(hit)
        }
        return hits
    }

    func show(_ hit: SearchHit, query: String) {
        guard let sel = searchResults[hit.id] else { go(to: hit.locator); return }
        sel.color = .systemOrange
        pdfView.highlightedSelections = [sel]
        pdfView.go(to: sel)
    }

    func clearSearch() { pdfView.highlightedSelections = nil }

    // MARK: Speech

    func speechUnit(fromVisible: Bool) async -> SpeechUnit? {
        if fromVisible { speechPage = pageIndex }
        guard let page = document.page(at: speechPage) else { return nil }
        if !fromVisible { pdfView.go(to: page) }
        return SpeechUnit(text: page.string ?? "", baseOffset: 0)
    }

    func highlightSpeech(range: NSRange?) {
        guard let range, settings.ttsHighlight, let page = document.page(at: speechPage),
              let sel = page.selection(for: range) else {
            pdfView.highlightedSelections = nil
            return
        }
        sel.color = .systemBlue.withAlphaComponent(0.35)
        pdfView.highlightedSelections = [sel]
        if pdfView.currentPage != page { pdfView.go(to: page) }
    }

    func advanceForSpeech() async -> Bool {
        guard speechPage < pageCount - 1 else { return false }
        speechPage += 1
        return true
    }

    // MARK: Hands-free

    func setAutoScroll(_ on: Bool) {
        autoTask?.cancel()
        guard on else { return }
        autoTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let continuous = self.pdfView.displayMode == .singlePageContinuous || self.pdfView.displayMode == .twoUpContinuous
                if continuous, self.scrollBy(self.settings.autoScrollSpeed / 30) {
                    try? await Task.sleep(for: .milliseconds(33))
                } else {
                    try? await Task.sleep(for: .seconds(self.settings.autoPageInterval))
                    if !Task.isCancelled { self.pdfView.goToNextPage(nil) }
                }
            }
        }
    }

    /// Scrolls the document view; returns false if scrolling is not possible.
    private func scrollBy(_ delta: Double) -> Bool {
        #if os(iOS)
        guard let sv = pdfView.subviews.compactMap({ $0 as? UIScrollView }).first else { return false }
        let maxY = sv.contentSize.height - sv.bounds.height
        guard sv.contentOffset.y < maxY else { return false }
        sv.contentOffset.y = min(maxY, sv.contentOffset.y + delta)
        return true
        #else
        guard let sv = pdfView.documentView?.enclosingScrollView else { return false }
        let clip = sv.contentView
        var origin = clip.bounds.origin
        let flipped = pdfView.documentView?.isFlipped ?? true
        origin.y += flipped ? delta : -delta
        clip.scroll(to: origin)
        sv.reflectScrolledClipView(clip)
        return true
        #endif
    }

    // MARK: Annotations

    func addHighlight(color: HighlightColor) -> (text: String, start: Int, end: Int, locator: Locator)? {
        guard let sel = pdfView.currentSelection, let text = sel.string, !text.isEmpty else { return nil }
        let type: PDFAnnotationSubtype = color == .underline ? .underline : .highlight
        var firstPage = pageIndex
        for line in sel.selectionsByLine() {
            for page in line.pages {
                let ann = PDFAnnotation(bounds: line.bounds(for: page), forType: type, withProperties: nil)
                ann.color = Self.platformColor(color)
                page.addAnnotation(ann)
                firstPage = min(firstPage, document.index(for: page))
            }
        }
        pdfView.clearSelection()
        selection = nil
        document.write(to: url)
        return (text, -1, -1, Locator(page: firstPage))
    }

    static func platformColor(_ c: HighlightColor) -> PlatformColorBridgeColor {
        switch c {
        case .yellow: .systemYellow.withAlphaComponent(0.5)
        case .green: .systemGreen.withAlphaComponent(0.45)
        case .blue: .systemBlue.withAlphaComponent(0.4)
        case .pink: .systemPink.withAlphaComponent(0.4)
        case .underline: .systemRed
        }
    }

    func refreshHighlights(_ items: [HighlightItem]) {}

    func thumbnail(for index: Int, size: CGSize) -> PlatformImage? {
        document.page(at: index)?.thumbnail(of: size, for: .cropBox)
    }
}

#if os(iOS)
typealias PlatformColorBridgeColor = UIColor
extension PDFReaderController: UIGestureRecognizerDelegate {
    nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

struct PDFReaderView: UIViewRepresentable {
    let controller: PDFReaderController
    func makeUIView(context: Context) -> PDFView { controller.pdfView }
    func updateUIView(_ view: PDFView, context: Context) {}
}
#else
typealias PlatformColorBridgeColor = NSColor
struct PDFReaderView: NSViewRepresentable {
    let controller: PDFReaderController
    func makeNSView(context: Context) -> PDFView { controller.pdfView }
    func updateNSView(_ view: PDFView, context: Context) {}
}
#endif

/// Grid of page thumbnails for quick navigation.
struct PDFPagesGrid: View {
    let controller: PDFReaderController
    var onSelect: (Int) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 16)], spacing: 16) {
                    ForEach(0..<controller.pageCount, id: \.self) { i in
                        Button { onSelect(i) } label: {
                            VStack(spacing: 4) {
                                PDFThumb(controller: controller, index: i)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 4)
                                            .strokeBorder(i == controller.pageIndex ? Color.accentColor : .clear, lineWidth: 3)
                                    }
                                Text("\(i + 1)").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .id(i)
                    }
                }
                .padding()
            }
            .onAppear { proxy.scrollTo(controller.pageIndex, anchor: .center) }
        }
    }
}

private struct PDFThumb: View {
    let controller: PDFReaderController
    let index: Int
    @State private var image: PlatformImage?

    var body: some View {
        Group {
            if let image { Image(platformImage: image).resizable().scaledToFit() }
            else { Rectangle().fill(.quaternary).aspectRatio(0.72, contentMode: .fit) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .shadow(radius: 1)
        .task { image = controller.thumbnail(for: index, size: CGSize(width: 200, height: 280)) }
    }
}
