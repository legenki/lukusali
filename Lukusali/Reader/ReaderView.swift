import SwiftUI
import SwiftData
import Translation
#if os(iOS)
import UIKit
#endif

struct ReaderContainerView: View {
    let request: ReaderRequest
    @Environment(\.dismiss) private var dismiss
    @State private var session: ReaderSession?
    @State private var error: String?
    #if os(macOS)
    @State private var window = ReaderWindows.Window()
    #endif

    private var startLocator: Locator? {
        #if os(macOS)
        if let jump = window.jump?.locator { return jump }
        #endif
        return request.locator
    }

    var body: some View {
        ZStack {
            if let session {
                ReaderView(session: session, startLocator: startLocator ?? session.book.locator) { close() }
            } else if let error {
                VStack(spacing: 16) {
                    ContentUnavailableView("Can't Open Book", systemImage: "exclamationmark.triangle", description: Text(error))
                    Button("Close") { close() }.buttonStyle(.glassProminent)
                }
            } else {
                ProgressView("Opening…")
            }
        }
        .task(id: request.id) {
            #if os(macOS)
            guard ReaderWindows.shared.claim(request, for: window) else { return dismiss() }
            #endif
            await open()
        }
        #if os(macOS)
        .onChange(of: window.jump) { _, jump in
            if let locator = jump?.locator { session?.engine.go(to: locator) }
        }
        .onDisappear { ReaderWindows.shared.release(request, by: window) }
        #endif
    }

    private func open() async {
        guard let book = LibraryStore.shared.book(uid: request.bookID) else {
            error = String(localized: "The book is no longer in the library.")
            return
        }
        do {
            session = try await ReaderSession.open(book: book)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func close() {
        session?.saveProgress()
        if SpeechController.shared.isActive { SpeechController.shared.stop() }
        ReaderRouter.shared.presented = nil
        dismiss()
    }
}

enum ReaderSheet: String, Identifiable {
    case contents, search, appearance, speech, info, rsvp
    var id: String { rawValue }
}

struct ReaderView: View {
    @Bindable var session: ReaderSession
    let startLocator: Locator?
    var onClose: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @Environment(\.appearsActive) private var appearsActive
    #endif
    @FocusState private var keysActive: Bool
    @State private var settings = SettingsStore.shared
    @State private var speech = SpeechController.shared
    @State private var search = ReaderSearchModel()
    @State private var chrome = true
    @State private var chromeTouched = false
    @State private var sheet: ReaderSheet?
    @State private var dragProgress: Double?
    @State private var dictionaryTerm: DictionaryTerm?
    @State private var translateText = ""
    @State private var showTranslation = false
    @State private var started = false
    @State private var saveTask: Task<Void, Never>?
    @State private var cleanupTask: Task<Void, Never>?
    @State private var tracker: ReadingTracker?

    private var engine: any ReaderEngine { session.engine }
    private var s: ReaderSettings { settings.reader }
    /// The book's own page cleanup, or the last one chosen.
    private var pageCleanup: PageCleanupSettings { session.book.pageCleanup ?? s.pageCleanup }
    private var isPDF: Bool { engine is PDFReaderController }
    private var isComic: Bool { engine is ComicReaderController }

    var body: some View {
        NavigationStack {
            readerContent
                .overlay { themeOverlay }
                .overlay(alignment: .bottom) { bottomControls }
                .overlay(alignment: .bottom) { footer }
                .navigationTitle(session.book.title)
                .inlineNavigationTitle()
                .toolbar { toolbarContent }
                #if os(iOS)
                .toolbar(chrome ? .visible : .hidden, for: .navigationBar)
                .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
                #endif
        }
        #if os(iOS)
        .statusBarHidden(!chrome)
        .persistentSystemOverlays(chrome ? .automatic : .hidden)
        #endif
        // A light page needs dark controls, even when the system is in Dark Mode.
        .preferredColorScheme(s.isDark ? .dark : .light)
        .sheet(item: $sheet) { which in sheetView(which).macSheetSize() }
        .sheet(item: $dictionaryTerm) { term in DictionarySheet(term: term.text, language: session.book.language).macSheetSize() }
        .sheet(isPresented: footnoteBinding) {
            FootnoteSheet(text: (engine as? WebReaderController)?.footnote ?? "").macSheetSize()
        }
        .translationPresentation(isPresented: $showTranslation, text: translateText)
        .onAppear(perform: begin)
        .onDisappear {
            tracker?.flush()
            session.saveProgress()
            PlatformActions.setIdleTimerDisabled(false)
            if session.isAutoScrolling { session.toggleAutoScroll() }
        }
        .onChange(of: engine.locator) { _, _ in
            scheduleSave()
            // Swipes and scrolls inside the web view, PDF or comic don't reach SwiftUI; they arrive as
            // locator changes. Any movement, small or backward, keeps the idle timer alive; only a small
            // forward step counts as a page.
            tracker?.input()
            tracker?.progressChanged(to: engine.progress)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { tracker?.resume() } else { tracker?.pause() }
        }
        #if os(macOS)
        // Switching to this window moves the reading time to its book.
        .onChange(of: appearsActive) { _, active in if active { tracker?.input() } }
        #endif
        .onChange(of: settings.reader) { _, new in engine.applySettings(new) }
        .onChange(of: pageCleanup) { _, new in
            // A dragged Strength slider changes many times a second; redraw once it settles.
            cleanupTask?.cancel()
            cleanupTask = Task {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                (engine as? PageCleanupTarget)?.applyPageCleanup(new)
            }
        }
        .focusable()
        .focused($keysActive)
        .focusEffectDisabled()
        // Keys should turn pages at once, before the first click in the page.
        .task { keysActive = true }
        // The web page handles these keys itself once it is clicked. Until then they arrive here.
        .onKeyPress(.rightArrow) { turnPage(forward: true, arrow: true) }
        .onKeyPress(.leftArrow) { turnPage(forward: false, arrow: true) }
        .onKeyPress(.pageDown) { turnPage(forward: true) }
        .onKeyPress(.pageUp) { turnPage(forward: false) }
        .onKeyPress(keys: [.space], phases: [.down, .repeat]) { turnPage(forward: !$0.modifiers.contains(.shift)) }
        .onKeyPress(.escape) {
            if engine.selection != nil { engine.selection = nil; return .handled }
            return .ignored
        }
    }

    /// Arrows turn pages only where there are pages, as they do inside the web page.
    private func turnPage(forward: Bool, arrow: Bool = false) -> KeyPress.Result {
        tracker?.input()
        if arrow, !isPDF, !isComic, s.layout != .paged { return .ignored }
        if forward { engine.nextPage() } else { engine.previousPage() }
        return .handled
    }

    // MARK: Content

    @ViewBuilder
    private var readerContent: some View {
        ZStack {
            // Under the PDF invert overlay the backdrop must be white so it ends up black.
            (isPDF && s.pdfApplyTheme && s.isDark ? Color.white : Color(hex: s.backgroundHex))
                .ignoresSafeArea()
            if let web = engine as? WebReaderController {
                WebReaderView(controller: web)
                    .ignoresSafeArea()
                if web.isLoading { DelayedSpinner() }
            } else if let pdf = engine as? PDFReaderController {
                PDFReaderView(controller: pdf).ignoresSafeArea(edges: .bottom)
            } else if let comic = engine as? ComicReaderController {
                ComicReaderView(controller: comic, onTap: handleTap).ignoresSafeArea()
            }
        }
    }

    @ViewBuilder
    private var themeOverlay: some View {
        ZStack {
            if isPDF && s.pdfApplyTheme {
                if s.isDark {
                    Color.white.blendMode(.difference)
                } else if s.theme == .sepia {
                    Color(hex: "#F4E4C4").blendMode(.multiply)
                } else if s.theme == .paper {
                    Color(hex: "#F7F3E8").blendMode(.multiply)
                }
            }
            if s.dimLevel > 0 { Color.black.opacity(s.dimLevel * 0.75) }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var footer: some View {
        if !chrome && s.showProgressFooter && !isComic {
            Text("\(Formatters.percent(engine.progress)) · \(engine.positionLabel)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Color(hex: s.foregroundHex).opacity(0.55))
                .lineLimit(1)
                .padding(.horizontal, 24)
                .padding(.bottom, 2)
                .allowsHitTesting(false)
        }
    }

    // MARK: Bottom glass controls

    @ViewBuilder
    private var bottomControls: some View {
        GlassEffectContainer(spacing: 10) {
            VStack(spacing: 10) {
                if let sel = engine.selection {
                    SelectionBar(selection: sel, canHighlight: engine.supportsTextFeatures,
                                 onHighlight: { session.addHighlight($0, context: context) },
                                 onDefine: { define(sel.text) },
                                 onTranslate: { translateText = sel.text; showTranslation = true },
                                 onSpeak: { QuickSpeaker.shared.speak(sel.text, language: session.book.language) },
                                 onCopy: { PlatformActions.copy(sel.text); engine.selection = nil },
                                 onWeb: { if let u = PlatformActions.wikipediaURL(sel.text, language: session.book.language) { openURL(u) } })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if speech.isActive {
                    SpeechMiniPlayer(speech: speech) { sheet = .speech }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if chrome {
                    progressBar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
            .frame(maxWidth: 680)
        }
        .animation(.smooth(duration: 0.25), value: chrome)
        .animation(.smooth(duration: 0.25), value: engine.selection)
        .animation(.smooth(duration: 0.25), value: speech.isActive)
    }

    private var progressBar: some View {
        HStack(spacing: 14) {
            Button { sheet = .contents } label: { Image(systemName: "list.bullet") }
                .help("Contents")
            VStack(spacing: 2) {
                Slider(value: Binding(get: { dragProgress ?? engine.progress }, set: { dragProgress = $0 }), in: 0...1) { editing in
                    if !editing, let p = dragProgress {
                        engine.go(toProgress: p)
                        dragProgress = nil
                    }
                }
                Text(dragProgress.map { Formatters.percent($0) } ?? "\(engine.positionLabel)  ·  \(Formatters.percent(engine.progress))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Button { sheet = .appearance } label: { Image(systemName: "textformat.size") }
                .help("Appearance")
        }
        .font(.title3)
        .buttonStyle(.plain)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        #if os(iOS)
        ToolbarItem(placement: .topBarLeading) {
            Button { onClose() } label: { Image(systemName: "xmark") }
                .accessibilityLabel("Close")
        }
        #endif
        ToolbarItemGroup(placement: .primaryAction) {
            if !isComic || (engine as? ComicReaderController)?.isSearchable == true {
                Button { sheet = .search } label: { Image(systemName: "magnifyingglass") }
                    .help("Search in Book")
                    .keyboardShortcut("f", modifiers: .command)
            }
            Button { session.toggleBookmark(context: context) } label: {
                Image(systemName: session.currentBookmark == nil ? "bookmark" : "bookmark.fill")
            }
            .help(session.currentBookmark == nil ? "Add Bookmark" : "Remove Bookmark")
            .accessibilityLabel(session.currentBookmark == nil ? "Add Bookmark" : "Remove Bookmark")
            .keyboardShortcut("d", modifiers: .command)
            Menu {
                if engine.supportsTextFeatures {
                    Button { startSpeech() } label: { Label("Read Aloud", systemImage: "speaker.wave.2") }
                }
                Button { session.toggleAutoScroll() } label: {
                    Label(session.isAutoScrolling ? "Stop Auto-Scroll" : "Auto-Scroll", systemImage: "arrow.down.doc")
                }
                if engine.supportsTextFeatures {
                    Button { sheet = .rsvp } label: { Label("Speed Reading", systemImage: "eye") }
                }
                #if os(macOS)
                Button { sheet = .contents } label: { Label("Contents", systemImage: "list.bullet") }
                Button { sheet = .appearance } label: { Label("Appearance", systemImage: "textformat.size") }
                #endif
                Divider()
                Button { sheet = .info } label: { Label("Book Info", systemImage: "info.circle") }
                ShareLink(item: session.fileURL) { Label("Share File", systemImage: "square.and.arrow.up") }
            } label: {
                Image(systemName: "ellipsis")
            }
        }
    }

    @ViewBuilder
    private func sheetView(_ which: ReaderSheet) -> some View {
        switch which {
        case .contents:
            ContentsSheet(session: session) { sheet = nil }
                .presentationDetents([.medium, .large])
        case .search:
            SearchSheet(engine: engine, model: search) { sheet = nil }
                .presentationDetents([.medium, .large])
        case .appearance:
            AppearanceSheet(isPDF: isPDF, isComic: isComic, book: session.book)
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        case .speech:
            SpeechSheet(session: session)
                .presentationDetents([.medium, .large])
        case .info:
            BookInfoSheet(book: session.book, fileURL: session.fileURL)
        case .rsvp:
            RSVPView(engine: engine, language: session.book.language)
                #if os(macOS)
                .frame(minWidth: 640, minHeight: 420)
                #endif
        }
    }

    private var footnoteBinding: Binding<Bool> {
        Binding(get: { (engine as? WebReaderController)?.footnote != nil },
                set: { if !$0 { (engine as? WebReaderController)?.footnote = nil } })
    }

    // MARK: Actions

    private func begin() {
        if s.keepScreenOn { PlatformActions.setIdleTimerDisabled(true) }
        if let web = engine as? WebReaderController { web.onTap = handleTap }
        if let pdf = engine as? PDFReaderController { pdf.onTap = handleTap }
        (engine as? PageCleanupTarget)?.applyPageCleanup(pageCleanup)
        engine.refreshHighlights(session.book.highlights)
        guard !started else { return }
        started = true
        if let web = engine as? WebReaderController {
            web.start(at: startLocator)
        } else {
            Task {
                try? await Task.sleep(for: .milliseconds(80))
                engine.go(to: startLocator ?? .start)
            }
        }
        #if os(iOS)
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            if !chromeTouched && engine.selection == nil && sheet == nil { withAnimation { chrome = false } }
        }
        #endif
        let scroll = engine is WebReaderController && s.layout != .paged
        // Paged books jump to the saved page after a short delay; that jump is not reading. When the
        // saved page is the first one there is no jump, so the first real page turn must count.
        let pageCount = (engine as? PDFReaderController)?.pageCount ?? (engine as? ComicReaderController)?.pageCount
        let restoring = pageCount.map { min(startLocator?.page ?? 0, $0 - 1) > 0 } ?? true
        tracker = ReadingTracker(book: session.book, progress: engine.progress, isScrollMode: scroll,
                                 pageCount: pageCount, restoring: restoring)
        tracker?.input()
    }

    private func handleTap(_ p: CGPoint) {
        tracker?.input()
        chromeTouched = true
        guard s.tapZones else { withAnimation { chrome.toggle() }; return }
        if p.x < 0.27 { engine.previousPage() }
        else if p.x > 0.73 { engine.nextPage() }
        else { withAnimation { chrome.toggle() } }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            session.saveProgress()
        }
    }

    private func define(_ text: String) {
        #if os(iOS)
        dictionaryTerm = DictionaryTerm(text: text)
        #else
        if let u = PlatformActions.lookUpURL(text) { openURL(u) }
        #endif
    }

    private func startSpeech() {
        Task { await speech.start(engine: engine, language: session.book.language, title: session.book.title) }
    }
}

struct DictionaryTerm: Identifiable { let id = UUID(); let text: String }

@Observable
final class ReaderSearchModel {
    var query = ""
    var results: [SearchHit] = []
    var isSearching = false
    var searchedQuery = ""
}

/// A spinner that appears only if loading takes noticeably long, so quick page loads don't flash.
private struct DelayedSpinner: View {
    @State private var visible = false
    var body: some View {
        ProgressView()
            .controlSize(.large)
            .opacity(visible ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(400))
                withAnimation(.easeIn(duration: 0.2)) { visible = true }
            }
            .allowsHitTesting(false)
    }
}

extension View {
    /// macOS sheets size to their content, which collapses lists and scroll views; give them room.
    func macSheetSize() -> some View {
        #if os(macOS)
        frame(minWidth: 480, idealWidth: 560, minHeight: 520, idealHeight: 640)
        #else
        self
        #endif
    }
}
