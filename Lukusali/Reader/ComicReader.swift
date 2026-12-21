import Foundation
import SwiftUI

@Observable
final class ComicReaderController: ReaderEngine, PageCleanupTarget {
    let book: ComicBook
    var pageIndex = 0
    var selection: TextSelection?
    var rtl = false
    var scrollTarget: Int?
    /// Bumped when page cleanup changes, so visible pages load again.
    var renderGeneration = 0
    @ObservationIgnored private(set) var cleanup = PageCleanupSettings.off
    @ObservationIgnored private var settings = ReaderSettings()
    @ObservationIgnored private var autoTask: Task<Void, Never>?
    @ObservationIgnored private var cache = NSCache<NSNumber, ImageBox>()

    final class ImageBox { let image: CGImage; init(_ i: CGImage) { image = i } }

    init(book: ComicBook) { self.book = book }

    var pageCount: Int { book.source.count }
    var toc: [TOCEntry] { book.toc }
    var supportsTextFeatures: Bool { false }
    /// Scanned books with an OCR layer can be searched.
    var isSearchable: Bool { book.source.hasText }
    var locator: Locator { Locator(page: pageIndex) }
    var progress: Double { pageCount <= 1 ? 0 : Double(pageIndex) / Double(pageCount - 1) }
    var positionLabel: String { String(localized: "Page \(pageIndex + 1) of \(pageCount)") }
    func describe(_ locator: Locator) -> String { String(localized: "Page \((locator.page ?? 0) + 1)") }

    func go(to locator: Locator) {
        let p = min(max(0, locator.page ?? 0), pageCount - 1)
        pageIndex = p
        scrollTarget = p
    }

    func go(toProgress p: Double) { go(to: Locator(page: Int((p * Double(pageCount - 1)).rounded()))) }
    func nextPage() { if pageIndex < pageCount - 1 { go(to: Locator(page: pageIndex + 1)) } }
    func previousPage() { if pageIndex > 0 { go(to: Locator(page: pageIndex - 1)) } }

    func applySettings(_ s: ReaderSettings) { settings = s; rtl = s.comicRTL }

    func applyPageCleanup(_ settings: PageCleanupSettings) {
        guard settings != cleanup else { return }
        cleanup = settings
        cache.removeAllObjects()
        renderGeneration += 1
    }

    func image(at index: Int, maxPixel: Int = 2600) async -> CGImage? {
        if let hit = cache.object(forKey: NSNumber(value: index)) { return hit.image }
        guard index >= 0, index < pageCount else { return nil }
        // Jumps and fast swipes create the pages scrolled past; don't decode those.
        try? await Task.sleep(for: .milliseconds(50))
        if Task.isCancelled || abs(index - pageIndex) > 2 { return nil }
        let source = book.source
        let settings = cleanup
        let img = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            source.image(at: index, maxPixel: maxPixel).map { PageCleaner.clean($0, settings) }
        }.value
        // A page cleaned with settings that changed meanwhile is shown but not kept.
        if let img, settings == cleanup { cache.setObject(ImageBox(img), forKey: NSNumber(value: index)) }
        return img
    }

    func search(_ query: String) async -> [SearchHit] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2, book.source.hasText else { return [] }
        let source = book.source, n = pageCount
        return await Task.detached(priority: .userInitiated) { () -> [SearchHit] in
            var hits: [SearchHit] = []
            for i in 0..<n where hits.count < 1000 {
                if Task.isCancelled { break }
                guard let text = source.text(at: i) else { continue }
                let flat = text.replacingOccurrences(of: "\n", with: " ")
                var from = flat.startIndex
                while hits.count < 1000,
                      let r = flat.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: from..<flat.endIndex) {
                    let lo = flat.index(r.lowerBound, offsetBy: -60, limitedBy: flat.startIndex) ?? flat.startIndex
                    let hi = flat.index(r.upperBound, offsetBy: 60, limitedBy: flat.endIndex) ?? flat.endIndex
                    let snippet = String(flat[lo..<hi])
                    let start = flat.distance(from: lo, to: r.lowerBound)
                    hits.append(SearchHit(locator: Locator(page: i), snippet: snippet,
                                          matchRange: start..<(start + flat.distance(from: r.lowerBound, to: r.upperBound)),
                                          label: String(localized: "Page \(i + 1)"), ordinal: hits.count))
                    from = r.upperBound
                }
            }
            return hits
        }.value
    }

    func show(_ hit: SearchHit, query: String) { go(to: hit.locator) }
    func clearSearch() {}
    func speechUnit(fromVisible: Bool) async -> SpeechUnit? { nil }
    func highlightSpeech(range: NSRange?) {}
    func advanceForSpeech() async -> Bool { false }
    func addHighlight(color: HighlightColor) -> (text: String, start: Int, end: Int, locator: Locator)? { nil }
    func refreshHighlights(_ items: [HighlightItem]) {}

    func setAutoScroll(_ on: Bool) {
        autoTask?.cancel()
        guard on else { return }
        autoTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(self?.settings.autoPageInterval ?? 20))
                guard !Task.isCancelled, let self else { return }
                self.nextPage()
            }
        }
    }
}

struct ComicReaderView: View {
    @Bindable var controller: ComicReaderController
    var onTap: (CGPoint) -> Void

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(0..<controller.pageCount, id: \.self) { i in
                            ComicPage(controller: controller, index: i)
                                .frame(width: geo.size.width, height: geo.size.height)
                                .id(i)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollIndicators(.hidden)
                .scrollPosition(id: Binding(get: { controller.pageIndex }, set: { if let v = $0 { controller.pageIndex = v } }))
                .environment(\.layoutDirection, controller.rtl ? .rightToLeft : .leftToRight)
                .onChange(of: controller.scrollTarget) { _, target in
                    guard let target else { return }
                    withAnimation(.snappy) { proxy.scrollTo(target) }
                    controller.scrollTarget = nil
                }
                .onTapGesture { location in
                    onTap(CGPoint(x: location.x / max(1, geo.size.width), y: location.y / max(1, geo.size.height)))
                }
            }
        }
        .background(controller.book.isScan ? Color.clear : Color.black)
    }
}

private struct ComicPage: View {
    let controller: ComicReaderController
    let index: Int
    @State private var image: CGImage?
    @State private var loadedGeneration = -1
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(zoom * pinch)
                    .gesture(MagnifyGesture()
                        .updating($pinch) { v, s, _ in s = v.magnification }
                        .onEnded { v in zoom = min(4, max(1, zoom * v.magnification)) })
                    .onTapGesture(count: 2) { withAnimation { zoom = zoom > 1 ? 1 : 2 } }
            } else {
                ProgressView().tint(controller.book.isScan ? nil : .white)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .task(id: PageLoad(near: abs(index - controller.pageIndex) <= 2, generation: controller.renderGeneration)) {
            guard abs(index - controller.pageIndex) <= 2,
                  image == nil || loadedGeneration != controller.renderGeneration else { return }
            let generation = controller.renderGeneration
            // Keep the old page on screen until the new one is ready.
            if let fresh = await controller.image(at: index) {
                image = fresh
                loadedGeneration = generation
            }
        }
    }
}

private struct PageLoad: Hashable {
    let near: Bool
    let generation: Int
}
