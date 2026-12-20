import Foundation
import SwiftUI
import WebKit
import NaturalLanguage

enum WebCSS {
    /// Device (window) safe-area insets. Unlike the web view's own safe area, these
    /// don't change when the navigation bar is shown or hidden, so the text never jumps.
    static var deviceInsets: (top: CGFloat, bottom: CGFloat) {
        #if os(iOS)
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        let i = window?.safeAreaInsets ?? .zero
        return (i.top, i.bottom)
        #else
        return (0, 0)
        #endif
    }

    static func make(_ s: ReaderSettings, rtl: Bool) -> String {
        let bg = s.backgroundHex, fg = s.foregroundHex
        let link = s.useCustomLinkColor ? s.linkColor : (s.isDark ? "#6AB7FF" : "#0A5CC2")
        let font = ReaderFont.find(s.fontID).css
        let h = Int(s.horizontalMargin), v = Int(s.verticalMargin)
        // Keep lines near 70 characters: wide windows (iPad landscape, Mac) get wider margins.
        let measure = Int(s.fontSize * 36)
        let hy = s.hyphenate ? "auto" : "manual"
        var css = """
        :root { --lk-h: max(\(h)px, env(safe-area-inset-left), env(safe-area-inset-right), calc((100vw - \(measure)px) / 2));
          --lk-t: \(v + Int(deviceInsets.top))px; --lk-b: \(v + Int(deviceInsets.bottom))px; }
        html { background:\(bg) !important; -webkit-text-size-adjust:100%; touch-action:manipulation; }
        body { background:\(bg) !important; color:\(fg) !important; font-size:\(Int(s.fontSize))px !important;
          line-height:\(s.lineHeight) !important; margin:0 !important; padding:var(--lk-t) var(--lk-h) var(--lk-b) var(--lk-h) !important;
          box-sizing:border-box !important; overflow-wrap:break-word; -webkit-hyphens:\(hy); hyphens:\(hy);
          max-width:none !important; width:auto !important; }
        a, a * { color:\(link) !important; }
        img, video { max-width:100% !important; height:auto !important; } svg { max-width:100% !important; max-height:100vh; }
        body * { max-width:100% !important; box-sizing:border-box; }
        pre { white-space:pre-wrap !important; }
        ::highlight(lk-yellow) { background-color: rgba(255,214,10,.45); }
        ::highlight(lk-green) { background-color: rgba(52,199,89,.38); }
        ::highlight(lk-blue) { background-color: rgba(10,132,255,.30); }
        ::highlight(lk-pink) { background-color: rgba(255,55,95,.30); }
        ::highlight(lk-underline) { text-decoration: underline 2px rgba(255,59,48,.9); }
        ::highlight(lk-search) { background-color: rgba(255,149,0,.55); }
        ::highlight(lk-tts) { background-color: rgba(10,132,255,.25); }
        html:not(.lk-paged) body { min-height:100vh; }
        html.lk-paged { height:100vh !important; overflow:hidden !important; }
        html.lk-paged body { height:100vh !important; column-width:calc(100vw - 2 * var(--lk-h)) !important;
          column-gap:calc(2 * var(--lk-h)) !important; column-fill:auto !important; overflow:visible !important; }
        font[size="1"]{font-size:.75em} font[size="2"]{font-size:.875em} font[size="3"]{font-size:1em}
        font[size="4"]{font-size:1.15em} font[size="5"]{font-size:1.3em} font[size="6"]{font-size:1.5em}
        font[size="7"]{font-size:1.75em}
        html.lk-paged .lk-pb { break-after:column !important; -webkit-column-break-after:always !important; height:0; }
        html.lk-paged img, html.lk-paged svg { max-height:calc(100vh - var(--lk-t) - var(--lk-b) - 8px) !important; object-fit:contain; break-inside:avoid; }
        html.lk-paged body > *:first-child { margin-top:0 !important; }
        """
        if s.isDark || s.theme == .custom {
            css += "body *:not(a) { color:inherit !important; background-color:transparent !important; }\n"
            css += "img { filter: brightness(.88); }\n"
        }
        if !font.isEmpty {
            css += "body, body p, body div, body span, body li, body blockquote, body td { font-family:\(font) !important; }\n"
        }
        if s.overridePublisherStyles {
            css += """
            body p, body li, body blockquote, body dd { line-height:inherit !important; font-size:1em; }
            body p { margin:0 0 \(s.paragraphSpacing)em 0 !important; text-indent:\(s.firstLineIndent)em;
              text-align:\(s.justify ? "justify" : "start") !important; }
            body h1 + p, body h2 + p, body h3 + p, body h4 + p { text-indent:0; }

            """
        } else if s.justify {
            css += "body p { text-align:justify; }\n"
        }
        if s.dropCaps {
            css += """
            h1 + p::first-letter, h2 + p::first-letter, h3 + p::first-letter, section > p:first-of-type::first-letter {
              float:left; font-size:3.1em; line-height:.85; padding:.05em .08em 0 0; font-weight:600; }

            """
        }
        if rtl || s.forceRTL {
            css += "html.lk-paged body { direction:ltr !important; } html.lk-paged body > * { direction:rtl; text-align:right; } html:not(.lk-paged) body { direction:rtl; }\n"
        }
        css += s.customCSS
        return css
    }
}

private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WebReaderController?
    init(_ t: WebReaderController) { target = t }
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.handle(message.body)
    }
}

@Observable
final class WebReaderController: NSObject, ReaderEngine, WKNavigationDelegate {
    let book: WebBook
    var chapterIndex = 0
    var page = 0
    var pages = 1
    var chapterFraction = 0.0
    var selection: TextSelection?
    var footnote: String?
    var isLoading = true
    var heading = ""

    @ObservationIgnored var onTap: ((CGPoint) -> Void)?
    @ObservationIgnored let webView: WKWebView
    @ObservationIgnored private var settings = ReaderSettings()
    @ObservationIgnored private var pendingLocator: Locator?
    @ObservationIgnored private var afterLoad: [() -> Void] = []
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var highlights: [HighlightItem] = []
    @ObservationIgnored private var chapterTexts: [String]?
    @ObservationIgnored private var autoScroll = false
    @ObservationIgnored private var autoTask: Task<Void, Never>?
    @ObservationIgnored private let cumulative: [Double]
    @ObservationIgnored private let total: Double
    @ObservationIgnored private let docLang: String?

    private static func detectLanguage(_ book: WebBook) -> String? {
        var sample = ""
        for ch in book.chapters.prefix(4) where sample.count < 4000 {
            if let html = try? String(contentsOf: ch.url, encoding: .utf8) {
                sample += HTMLText.plainText(fromHTML: html).prefix(2000)
            }
        }
        let r = NLLanguageRecognizer()
        r.processString(sample)
        return r.dominantLanguage?.rawValue
    }

    init(book: WebBook) {
        self.book = book
        var c: [Double] = [0]
        for ch in book.chapters { c.append(c.last! + Double(ch.weight)) }
        cumulative = c
        total = max(1, c.last!)

        // Hyphenation needs a lang attribute; plain formats (TXT, HTML, RTF, DOCX) rarely have one.
        docLang = (book.language ?? Self.detectLanguage(book))?.replacingOccurrences(of: "'", with: "")
        webView = WebViewPool.take()
        super.init()
        webView.configuration.userContentController.add(WeakScriptHandler(self), name: "lk")
        webView.navigationDelegate = self
        webView.allowsLinkPreview = false
        #if os(iOS)
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        #else
        webView.setValue(false, forKey: "drawsBackground")
        #endif
        #if DEBUG
        webView.isInspectable = true
        #endif
    }

    // MARK: ReaderEngine basics

    var supportsTextFeatures: Bool { true }
    var toc: [TOCEntry] { book.toc }
    var locator: Locator { Locator(chapter: chapterIndex, fraction: chapterFraction) }

    var progress: Double {
        guard chapterIndex < book.chapters.count else { return 0 }
        return (cumulative[chapterIndex] + chapterFraction * Double(book.chapters[chapterIndex].weight)) / total
    }

    var isRTL: Bool { book.rtl || settings.forceRTL }

    func chapterTitle(_ index: Int) -> String? {
        let inChapter = book.toc.filter { $0.locator.chapter == index }
        if let whole = inChapter.first(where: { $0.locator.anchor == nil }) { return whole.title }
        // Only anchored entries here and no heading reached yet: we're before the first of them.
        if !inChapter.isEmpty { return book.toc.last { $0.locator.chapter < index }?.title }
        return book.toc.last { $0.locator.chapter <= index }?.title ?? book.chapters[safe: index]?.title
    }

    var positionLabel: String {
        let title = heading.isEmpty ? chapterTitle(chapterIndex) : heading
        let pos: String
        if settings.layout == .paged {
            pos = String(localized: "Page \(page + 1) of \(pages)")
        } else {
            pos = Formatters.percent(chapterFraction)
        }
        return [title, pos].compactMap { $0 }.joined(separator: " · ")
    }

    func describe(_ locator: Locator) -> String {
        let title = chapterTitle(locator.chapter) ?? String(localized: "Section \(locator.chapter + 1)")
        return "\(title) · \(Formatters.percent(locator.fraction))"
    }

    // MARK: Navigation

    func start(at locator: Locator?) {
        let loc = locator ?? .start
        loadChapter(min(max(0, loc.chapter), book.chapters.count - 1), locator: loc)
    }

    private func loadChapter(_ index: Int, locator: Locator) {
        guard book.chapters.indices.contains(index) else { return }
        pendingLocator = locator
        loaded = false
        isLoading = true
        selection = nil
        chapterIndex = index
        chapterFraction = locator.fraction
        heading = ""
        // Same read-access root the warm-up used, so WebKit keeps the running process.
        let cacheRoot = LibraryStore.cacheRoot.standardizedFileURL.path
        let access = book.root.standardizedFileURL.path.hasPrefix(cacheRoot) ? LibraryStore.cacheRoot : book.root
        webView.loadFileURL(book.chapters[index].url, allowingReadAccessTo: access)
    }

    private func loadAndWait(_ index: Int, locator: Locator) async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            afterLoad.append { cont.resume() }
            loadChapter(index, locator: locator)
        }
    }

    func go(to locator: Locator) {
        if locator.chapter == chapterIndex && loaded {
        js("lk.apply(\(jsString(WebCSS.make(settings, rtl: book.rtl))), '\(settings.layout.rawValue)', \(locator.fraction), \(jsString(locator.anchor)), \(locator.textOffset ?? -1))")
        } else {
            loadChapter(locator.chapter, locator: locator)
        }
    }

    func go(toProgress p: Double) {
        let target = min(max(0, p), 1) * total
        var i = 0
        while i < book.chapters.count - 1 && cumulative[i + 1] <= target { i += 1 }
        let w = Double(book.chapters[i].weight)
        go(to: Locator(chapter: i, fraction: min(1, max(0, (target - cumulative[i]) / w))))
    }

    func nextPage() {
        if isRTL && settings.layout == .paged { return turn(forward: false) }
        turn(forward: true)
    }

    func previousPage() {
        if isRTL && settings.layout == .paged { return turn(forward: true) }
        turn(forward: false)
    }

    private func turn(forward: Bool) {
        evaluate(forward ? "lk.next()" : "lk.prev()") { [weak self] result in
            guard let self, (result as? Bool) == false else { return }
            if forward, self.chapterIndex < self.book.chapters.count - 1 {
                self.loadChapter(self.chapterIndex + 1, locator: Locator(chapter: self.chapterIndex + 1, fraction: 0))
            } else if !forward, self.chapterIndex > 0 {
                self.loadChapter(self.chapterIndex - 1, locator: Locator(chapter: self.chapterIndex - 1, fraction: 1))
            }
        }
    }

    // MARK: Settings

    func applySettings(_ s: ReaderSettings) {
        let layoutChanged = s.layout != settings.layout
        settings = s
        #if os(iOS)
        webView.scrollView.isScrollEnabled = s.layout == .scroll
        webView.scrollView.bounces = s.layout == .scroll
        #endif
        webView.underPageBackgroundColor = PlatformColorBridge.color(hex: s.backgroundHex)
        if loaded {
            go(to: Locator(chapter: chapterIndex, fraction: chapterFraction))
            if layoutChanged && autoScroll { setAutoScroll(true) }
        }
    }

    // MARK: JS bridge

    func handle(_ body: Any) {
        guard let dict = body as? [String: Any], let type = dict["type"] as? String else { return }
        switch type {
        case "pos":
            page = dict["page"] as? Int ?? 0
            pages = dict["pages"] as? Int ?? 1
            chapterFraction = dict["fraction"] as? Double ?? 0
            heading = dict["heading"] as? String ?? ""
        case "tap":
            let x = dict["x"] as? Double ?? 0.5, y = dict["y"] as? Double ?? 0.5
            if selection != nil { selection = nil; return }
            onTap?(CGPoint(x: x, y: y))
        case "sel":
            let text = (dict["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { selection = nil } else {
                selection = TextSelection(text: text, start: dict["start"] as? Int ?? -1, end: dict["end"] as? Int ?? -1)
            }
        case "note":
            footnote = dict["text"] as? String
        case "swipe", "key":
            (dict["dir"] as? String) == "next" ? nextPage() : previousPage()
        case "end":
            if autoScroll, chapterIndex < book.chapters.count - 1 {
                Task {
                    await loadAndWait(chapterIndex + 1, locator: Locator(chapter: chapterIndex + 1, fraction: 0))
                    if autoScroll { js("lk.autoScroll(\(settings.autoScrollSpeed))") }
                }
            }
        default: break
        }
    }

    private func js(_ script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func evaluate(_ script: String, _ done: @escaping (Any?) -> Void) {
        webView.evaluateJavaScript(script) { result, _ in done(result) }
    }

    /// When one document holds several anchored TOC entries, the page script names the
    /// current one in the footer from these, rather than from h1–h3 alone.
    private func tocAnchorsJSON(for chapter: Int) -> String {
        let entries = toc.filter { $0.locator.chapter == chapter && $0.locator.anchor != nil }
        guard entries.count > 1 else { return "null" }
        let pairs = entries.map { ["id": $0.locator.anchor!, "title": $0.title] }
        guard let data = try? JSONSerialization.data(withJSONObject: pairs),
              let s = String(data: data, encoding: .utf8) else { return "null" }
        return s
    }

    /// Of the given anchors in the loaded chapter, the last one at or before the current page.
    func lastAnchor(among ids: [String]) async -> String? {
        guard loaded, !ids.isEmpty,
              let data = try? JSONEncoder().encode(ids), let json = String(data: data, encoding: .utf8) else { return nil }
        return await evaluateAsync("lk.lastAnchor(\(json))") as? String
    }

    private func evaluateAsync(_ script: String) async -> Any? {
        await withCheckedContinuation { (cont: CheckedContinuation<Any?, Never>) in
            webView.evaluateJavaScript(script) { result, _ in
                nonisolated(unsafe) let r = result
                cont.resume(returning: r)
            }
        }
    }

    private func jsString(_ s: String?) -> String {
        guard let s else { return "null" }
        guard let data = try? JSONSerialization.data(withJSONObject: s, options: .fragmentsAllowed),
              let str = String(data: data, encoding: .utf8) else { return "''" }
        return str
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .cancel }
        if url.isFileURL {
            if navigationAction.navigationType == .linkActivated {
                let path = url.standardizedFileURL.path
                if let idx = book.chapters.firstIndex(where: { $0.url.standardizedFileURL.path == path }) {
                    if idx == chapterIndex, let frag = url.fragment {
                        js("lk.goAnchor(\(jsString(frag)))")
                        return .cancel
                    }
                    loadChapter(idx, locator: Locator(chapter: idx, anchor: url.fragment))
                    return .cancel
                }
            }
            return .allow
        }
        if navigationAction.navigationType == .linkActivated {
            #if os(iOS)
            await UIApplication.shared.open(url)
            #else
            NSWorkspace.shared.open(url)
            #endif
        }
        return url.scheme == "about" ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let url = webView.url, let idx = book.chapters.firstIndex(where: { $0.url.standardizedFileURL.path == url.standardizedFileURL.path }) {
            chapterIndex = idx
        }
        let loc = pendingLocator ?? Locator(chapter: chapterIndex, fraction: 0, anchor: webView.url?.fragment)
        pendingLocator = nil
        loaded = true
        isLoading = false
        if let docLang { js("if(!document.documentElement.lang){document.documentElement.lang='\(docLang)';}") }
        js("lk.tocAnchors=\(tocAnchorsJSON(for: chapterIndex));")
        js("lk.apply(\(jsString(WebCSS.make(settings, rtl: book.rtl))), '\(settings.layout.rawValue)', \(loc.fraction), \(jsString(loc.anchor)), \(loc.textOffset ?? -1))")
        refreshHighlights(highlights)
        let callbacks = afterLoad
        afterLoad = []
        // Give layout a moment to settle before follow-up actions.
        Task {
            try? await Task.sleep(for: .milliseconds(180))
            callbacks.forEach { $0() }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        let callbacks = afterLoad
        afterLoad = []
        callbacks.forEach { $0() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        self.webView(webView, didFail: navigation, withError: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        start(at: locator)
    }

    // MARK: Search

    private func loadChapterTexts() async -> [String] {
        if let chapterTexts { return chapterTexts }
        let urls = book.chapters.map(\.url)
        let texts = await Task.detached(priority: .userInitiated) {
            urls.map { url in
                (try? Data(contentsOf: url)).map { HTMLText.plainText(fromHTML: BookFiles.decodeText($0)) } ?? ""
            }
        }.value
        chapterTexts = texts
        return texts
    }

    func search(_ query: String) async -> [SearchHit] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        let texts = await loadChapterTexts()
        var hits: [SearchHit] = []
        for (i, text) in texts.enumerated() {
            var range = text.startIndex..<text.endIndex
            var ordinal = 0
            let count = max(1, text.count)
            while let r = text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: range) {
                let lo = text.index(r.lowerBound, offsetBy: -50, limitedBy: text.startIndex) ?? text.startIndex
                let hi = text.index(r.upperBound, offsetBy: 70, limitedBy: text.endIndex) ?? text.endIndex
                let prefix = text.distance(from: lo, to: r.lowerBound)
                let snippet = (lo > text.startIndex ? "…" : "") + String(text[lo..<hi]) + (hi < text.endIndex ? "…" : "")
                let shift = lo > text.startIndex ? 1 : 0
                let fraction = Double(text.distance(from: text.startIndex, to: r.lowerBound)) / Double(count)
                hits.append(SearchHit(locator: Locator(chapter: i, fraction: fraction), snippet: snippet,
                                      matchRange: (prefix + shift)..<(prefix + shift + q.count),
                                      label: chapterTitle(i) ?? String(localized: "Section \(i + 1)"), ordinal: ordinal))
                ordinal += 1
                range = r.upperBound..<text.endIndex
                if hits.count >= 1000 { return hits }
            }
        }
        return hits
    }

    func show(_ hit: SearchHit, query: String) {
        let script = "lk.findNth(\(jsString(query)), \(hit.ordinal))"
        if hit.locator.chapter == chapterIndex && loaded {
            js(script)
        } else {
            afterLoad.append { [weak self] in self?.js(script) }
            loadChapter(hit.locator.chapter, locator: hit.locator)
        }
    }

    func clearSearch() { js("lk.unmark('lk-search')") }

    // MARK: Speech

    func speechUnit(fromVisible: Bool) async -> SpeechUnit? {
        guard let dict = await evaluateAsync("lk.textFrom(\(fromVisible))") as? [String: Any],
              let text = dict["text"] as? String else { return nil }
        return SpeechUnit(text: text, baseOffset: dict["offset"] as? Int ?? 0)
    }

    func highlightSpeech(range: NSRange?) {
        guard let range, settings.ttsHighlight else { js("lk.unmark('lk-tts')"); return }
        js("lk.mark('lk-tts', \(range.location), \(range.location + range.length), true)")
    }

    func advanceForSpeech() async -> Bool {
        guard chapterIndex < book.chapters.count - 1 else { return false }
        await loadAndWait(chapterIndex + 1, locator: Locator(chapter: chapterIndex + 1, fraction: 0))
        return true
    }

    // MARK: Hands-free

    func setAutoScroll(_ on: Bool) {
        autoScroll = on
        autoTask?.cancel()
        js("lk.autoScroll(0)")
        guard on else { return }
        if settings.layout == .scroll {
            js("lk.autoScroll(\(settings.autoScrollSpeed))")
        } else {
            autoTask = Task { [weak self] in
                while !Task.isCancelled {
                    let interval = self?.settings.autoPageInterval ?? 20
                    try? await Task.sleep(for: .seconds(interval))
                    guard !Task.isCancelled, let self else { return }
                    self.nextPage()
                }
            }
        }
    }

    // MARK: Highlights

    func addHighlight(color: HighlightColor) -> (text: String, start: Int, end: Int, locator: Locator)? {
        guard let sel = selection, sel.start >= 0, sel.end > sel.start else { return nil }
        js("lk.clearSelection()")
        return (sel.text, sel.start, sel.end, Locator(chapter: chapterIndex, fraction: chapterFraction, textOffset: sel.start))
    }

    func refreshHighlights(_ items: [HighlightItem]) {
        highlights = items
        let mine = items.filter { $0.locator.chapter == chapterIndex }
        let list = mine.map { ["s": $0.start, "e": $0.end, "c": $0.colorRaw] as [String: Any] }
        guard let data = try? JSONSerialization.data(withJSONObject: list), let json = String(data: data, encoding: .utf8) else { return }
        js("lk.applyHighlights(\(json))")
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

enum PlatformColorBridge {
    #if os(iOS)
    static func color(hex: String) -> UIColor { UIColor(Color(hex: hex)) }
    #else
    static func color(hex: String) -> NSColor { NSColor(Color(hex: hex)) }
    #endif
}

#if os(iOS)
struct WebReaderView: UIViewRepresentable {
    let controller: WebReaderController
    func makeUIView(context: Context) -> WKWebView { controller.webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#else
struct WebReaderView: NSViewRepresentable {
    let controller: WebReaderController
    func makeNSView(context: Context) -> WKWebView { controller.webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
#endif

/// Hands out web views whose WebKit content process is already running, so a book opens
/// without the multi-second blank screen a brand-new web view costs. One spare is kept ready.
enum WebViewPool {
    private static var spare: WKWebView?

    static func warmUp() {
        guard spare == nil else { return }
        spare = make()
    }

    static func take() -> WKWebView {
        let view = spare ?? make()
        spare = nil
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            warmUp()
        }
        return view
    }

    private static func make() -> WKWebView {
        let config = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: WebReaderJS.source, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        config.userContentController = ucc
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        #if os(iOS)
        config.dataDetectorTypes = []
        #endif
        let view = WKWebView(frame: .zero, configuration: config)
        // Load a local file so the content process is already a file:// one; a book load then
        // needs no process swap.
        let root = LibraryStore.cacheRoot
        let blank = root.appending(path: "blank.html")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: blank.path) {
            try? Data("<!DOCTYPE html><html><body></body></html>".utf8).write(to: blank)
        }
        view.loadFileURL(blank, allowingReadAccessTo: root)
        return view
    }
}
