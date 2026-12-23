import SwiftUI
import SwiftData
import AVFoundation
#if os(iOS)
import UIKit
#endif

// MARK: - Selection bar

struct SelectionBar: View {
    let selection: TextSelection
    let canHighlight: Bool
    var onHighlight: (HighlightColor) -> Void
    var onDefine: () -> Void
    var onTranslate: () -> Void
    var onSpeak: () -> Void
    var onCopy: () -> Void
    var onWeb: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            if canHighlight {
                ForEach([HighlightColor.yellow, .green, .blue, .pink], id: \.self) { c in
                    Button { onHighlight(c) } label: {
                        Circle().fill(c.swatch).frame(width: 22, height: 22)
                            .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 1))
                    }
                    .accessibilityLabel("Highlight \(c.rawValue)")
                }
                Button { onHighlight(.underline) } label: { Image(systemName: "underline") }
                    .accessibilityLabel("Underline")
                Divider().frame(height: 22)
            }
            Button(action: onDefine) { Image(systemName: "character.book.closed") }.help("Look Up")
            Button(action: onTranslate) { Image(systemName: "translate") }.help("Translate")
            Button(action: onSpeak) { Image(systemName: "speaker.wave.2") }.help("Speak")
            Button(action: onCopy) { Image(systemName: "doc.on.doc") }.help("Copy")
            Button(action: onWeb) { Image(systemName: "globe") }.help("Wikipedia")
        }
        .buttonStyle(.plain)
        .font(.body)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

extension HighlightColor {
    var swatch: Color {
        switch self {
        case .yellow: .yellow
        case .green: .green
        case .blue: .blue
        case .pink: .pink
        case .underline: .red
        }
    }
}

// MARK: - Speech

struct SpeechMiniPlayer: View {
    let speech: SpeechController
    var onOpen: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Button { speech.skip(-1) } label: { Image(systemName: "backward.fill") }
            Button { speech.togglePause() } label: {
                Image(systemName: speech.isPaused ? "play.fill" : "pause.fill").frame(width: 22)
            }
            Button { speech.skip(1) } label: { Image(systemName: "forward.fill") }
            Text(speech.currentSentence)
                .font(.footnote)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onTapGesture(perform: onOpen)
            Button(action: onOpen) { Image(systemName: "slider.horizontal.3") }
            Button { speech.stop() } label: { Image(systemName: "xmark") }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

struct SpeechSheet: View {
    let session: ReaderSession
    @State private var settings = SettingsStore.shared
    @State private var speech = SpeechController.shared
    @State private var recording = false
    @State private var recordedURL: URL?
    @State private var recordError: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 28) {
                        Spacer()
                        Button { speech.skip(-1) } label: { Image(systemName: "backward.fill") }
                        Button {
                            if speech.isActive { speech.togglePause() }
                            else { Task { await speech.start(engine: session.engine, language: session.book.language, title: session.book.title) } }
                        } label: {
                            Image(systemName: speech.isActive && !speech.isPaused ? "pause.circle.fill" : "play.circle.fill")
                                .font(.system(size: 52))
                        }
                        Button { speech.skip(1) } label: { Image(systemName: "forward.fill") }
                        Spacer()
                    }
                    .buttonStyle(.plain)
                    .font(.title2)
                    if !speech.currentSentence.isEmpty {
                        Text(speech.currentSentence).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Section("Voice") {
                    LabeledContent("Speed") {
                        Slider(value: $settings.reader.ttsRate, in: 0...1) { if !$0 { speech.restartSentence() } }
                    }
                    LabeledContent("Pitch") {
                        Slider(value: $settings.reader.ttsPitch, in: 0.5...2) { if !$0 { speech.restartSentence() } }
                    }
                    NavigationLink {
                        VoicePicker(selection: $settings.reader.ttsVoiceID, language: session.book.language)
                    } label: {
                        LabeledContent("Voice", value: settings.reader.ttsVoiceID.flatMap { AVSpeechSynthesisVoice(identifier: $0)?.name } ?? String(localized: "Automatic"))
                    }
                    Toggle("Highlight spoken text", isOn: $settings.reader.ttsHighlight)
                }
                Section("Sleep Timer") {
                    Picker("Stop after", selection: Binding(
                        get: { speech.sleepEndsAt == nil ? 0 : -1 },
                        set: { speech.setSleepTimer(minutes: $0 > 0 ? $0 : nil) })) {
                        Text("Off").tag(0)
                        if speech.sleepEndsAt != nil { Text("Active").tag(-1) }
                        ForEach([5, 10, 15, 30, 45, 60, 90], id: \.self) { Text("\($0) min").tag($0) }
                    }
                    if let end = speech.sleepEndsAt {
                        Text("Stops at \(end.formatted(date: .omitted, time: .shortened))").foregroundStyle(.secondary)
                    }
                }
                Section {
                    Button {
                        Task { await record() }
                    } label: {
                        HStack {
                            Label("Record current chapter to audio", systemImage: "waveform.badge.plus")
                            if recording { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(recording)
                    if let recordedURL {
                        ShareLink(item: recordedURL) { Label(recordedURL.lastPathComponent, systemImage: "square.and.arrow.up") }
                    }
                    if let recordError { Text(recordError).foregroundStyle(.red).font(.footnote) }
                } header: { Text("Recording") } footer: {
                    Text("Saved as WAV in the Recordings folder.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Read Aloud")
            .inlineNavigationTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func record() async {
        recording = true
        recordError = nil
        defer { recording = false }
        guard let unit = await session.engine.speechUnit(fromVisible: true), !unit.text.isEmpty else {
            recordError = String(localized: "Nothing to record here.")
            return
        }
        let dir = LibraryStore.recordingsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = session.book.title.replacingOccurrences(of: "/", with: "-").prefix(60)
        let name = "\(safe) – \(session.engine.positionLabel.replacingOccurrences(of: "/", with: "-").prefix(40)).wav"
        let url = dir.appending(path: name)
        let s = settings.reader
        do {
            try await SpeechRecorder().record(text: unit.text, voiceID: s.ttsVoiceID, language: session.book.language,
                                              rate: s.ttsRate, pitch: s.ttsPitch, to: url)
            recordedURL = url
        } catch {
            recordError = error.localizedDescription
        }
    }
}

struct VoicePicker: View {
    @Binding var selection: String?
    let language: String?
    @State private var showAll = false

    private var voices: [AVSpeechSynthesisVoice] {
        let all = SpeechController.voices
        guard !showAll, let lang = language?.prefix(2) else { return all }
        let filtered = all.filter { $0.language.hasPrefix(lang) }
        return filtered.isEmpty ? all : filtered
    }

    var body: some View {
        List {
            Toggle("Show all languages", isOn: $showAll)
            Button { selection = nil } label: {
                HStack { Text("Automatic"); Spacer(); if selection == nil { Image(systemName: "checkmark") } }
            }
            ForEach(voices, id: \.identifier) { v in
                Button { selection = v.identifier; QuickSpeaker.shared.preview(v) } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(v.name)
                            Text("\(Locale.current.localizedString(forIdentifier: v.language) ?? v.language) · \(v.quality.label)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if selection == v.identifier { Image(systemName: "checkmark") }
                    }
                }
            }
        }
        .navigationTitle("Voice")
    }
}

extension AVSpeechSynthesisVoiceQuality {
    var label: String {
        switch self {
        case .premium: String(localized: "Premium")
        case .enhanced: String(localized: "Enhanced")
        default: String(localized: "Default")
        }
    }
}

final class QuickSpeaker {
    static let shared = QuickSpeaker()
    private let synth = AVSpeechSynthesizer()

    func speak(_ text: String, language: String?) {
        synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        if let id = SettingsStore.shared.reader.ttsVoiceID, let v = AVSpeechSynthesisVoice(identifier: id) { u.voice = v }
        else if let language { u.voice = AVSpeechSynthesisVoice(language: language) }
        synth.speak(u)
    }

    func preview(_ voice: AVSpeechSynthesisVoice) {
        synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: voice.name)
        u.voice = voice
        synth.speak(u)
    }
}

// MARK: - Contents, bookmarks, highlights

struct ContentsSheet: View {
    let session: ReaderSession
    var onDone: () -> Void
    @Environment(\.modelContext) private var context
    @State private var tab = 0
    @State private var anchorEntryID: UUID?

    private var engine: any ReaderEngine { session.engine }

    var body: some View {
        NavigationStack {
            Group {
                switch tab {
                case 0: tocList
                case 1: bookmarksList
                case 2: highlightsList
                default:
                    if let pdf = engine as? PDFReaderController {
                        PDFPagesGrid(controller: pdf) { pdf.go(to: Locator(page: $0)); onDone() }
                    }
                }
            }
            .navigationTitle(session.book.title)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Section", selection: $tab) {
                        Text("Contents").tag(0)
                        Text("Bookmarks").tag(1)
                        Text("Notes").tag(2)
                        if engine is PDFReaderController { Text("Pages").tag(3) }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: onDone) }
            }
        }
    }

    @ViewBuilder
    private var tocList: some View {
        if engine.toc.isEmpty {
            ContentUnavailableView("No Table of Contents", systemImage: "list.bullet")
        } else {
            ScrollViewReader { proxy in
                List(engine.toc) { entry in
                    Button {
                        engine.go(to: entry.locator)
                        onDone()
                    } label: {
                        HStack {
                            Text(entry.title)
                                .fontWeight(entry.level == 0 ? .semibold : .regular)
                                .padding(.leading, CGFloat(entry.level) * 16)
                            Spacer()
                            if isCurrent(entry) { Image(systemName: "bookmark.fill").foregroundStyle(.tint).font(.caption) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .id(entry.id)
                }
                .task {
                    await resolveAnchorEntry()
                    if let cur = currentEntry { proxy.scrollTo(cur.id, anchor: .center) }
                }
            }
        }
    }

    private func isAtOrBefore(_ e: TOCEntry) -> Bool {
        let cur = engine.locator
        if let p = cur.page { return (e.locator.page ?? 0) <= p }
        return e.locator.chapter <= cur.chapter
    }

    private func isCurrent(_ e: TOCEntry) -> Bool {
        currentEntry?.id == e.id
    }

    /// The entry being read. Single-file books (FB2, MOBI, HTML) have every entry in one chapter,
    /// so there the heading the reader reports for the current page decides.
    private var currentEntry: TOCEntry? {
        let cur = engine.locator
        if cur.page == nil, engine is WebReaderController {
            let inChapter = engine.toc.filter { $0.locator.chapter == cur.chapter }
            if inChapter.count > 1 {
                // Anchored entries in one document: the reader worked out which anchor we're past.
                if let anchorEntryID { return engine.toc.first { $0.id == anchorEntryID } }
                return nil
            }
        }
        return engine.toc.last(where: { isAtOrBefore($0) })
    }

    private func resolveAnchorEntry() async {
        guard let web = engine as? WebReaderController else { return }
        let inChapter = engine.toc.filter { $0.locator.chapter == engine.locator.chapter && $0.locator.anchor != nil }
        guard inChapter.count > 1 else { return }
        if let id = await web.lastAnchor(among: inChapter.compactMap(\.locator.anchor)) {
            anchorEntryID = inChapter.first { $0.locator.anchor == id }?.id
        } else {
            anchorEntryID = nil
        }
    }

    @ViewBuilder
    private var bookmarksList: some View {
        let items = session.book.bookmarks.sorted { $0.progress < $1.progress }
        if items.isEmpty {
            ContentUnavailableView("No Bookmarks", systemImage: "bookmark", description: Text("Tap the bookmark button while reading."))
        } else {
            List {
                ForEach(items) { b in
                    Button { engine.go(to: b.locator); onDone() } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(b.title.isEmpty ? engine.describe(b.locator) : b.title)
                            Text("\(Formatters.percent(b.progress)) · \(b.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions { Button("Delete", role: .destructive) { context.delete(b); try? context.save() } }
                }
            }
        }
    }

    @ViewBuilder
    private var highlightsList: some View {
        let items = session.book.highlights.sorted { ($0.locator.page ?? $0.locator.chapter, $0.start) < ($1.locator.page ?? $1.locator.chapter, $1.start) }
        if items.isEmpty {
            ContentUnavailableView("No Highlights", systemImage: "highlighter", description: Text("Select text to highlight it."))
        } else {
            List {
                ForEach(items) { h in
                    Button { engine.go(to: h.locator); onDone() } label: {
                        HStack(alignment: .top) {
                            RoundedRectangle(cornerRadius: 2).fill(h.color.swatch).frame(width: 4)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(h.text).lineLimit(4)
                                if !h.note.isEmpty { Text(h.note).font(.callout).foregroundStyle(.secondary) }
                                Text(engine.describe(h.locator)).font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button("Delete", role: .destructive) {
                            context.delete(h); try? context.save()
                            engine.refreshHighlights(session.book.highlights)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Search

struct SearchSheet: View {
    let engine: any ReaderEngine
    @Bindable var model: ReaderSearchModel
    var onDone: () -> Void
    @State private var task: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            List {
                if model.isSearching {
                    HStack { ProgressView(); Text("Searching…").foregroundStyle(.secondary) }
                } else if !model.searchedQuery.isEmpty {
                    Section(String(localized: "\(model.results.count) results")) {
                        ForEach(model.results) { hit in
                            Button {
                                engine.show(hit, query: model.searchedQuery)
                                onDone()
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(hit.label).font(.caption).foregroundStyle(.secondary)
                                    Text(highlighted(hit)).font(.callout).lineLimit(3)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .overlay {
                if !model.isSearching && !model.searchedQuery.isEmpty && model.results.isEmpty {
                    ContentUnavailableView.search(text: model.searchedQuery)
                }
            }
            .searchable(text: $model.query, prompt: "Search in book")
            .onSubmit(of: .search) { run() }
            #if os(macOS)
            // Return does not reach onSubmit from a sheet on the Mac, so search while typing.
            .onChange(of: model.query) { _, q in
                if q.trimmingCharacters(in: .whitespaces).count >= 2 { run(after: .milliseconds(300)) }
            }
            #endif
            .navigationTitle("Search")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear") { engine.clearSearch(); model.results = []; model.searchedQuery = ""; model.query = "" }
                }
                ToolbarItem(placement: .confirmationAction) {
                    // On the Mac this would be the default button, and Return would close the sheet instead of searching.
                    Button("Done", action: onDone).keyboardShortcut(nil)
                }
            }
        }
    }

    private func run(after delay: Duration = .zero) {
        let q = model.query
        task?.cancel()
        task = Task {
            if delay > .zero {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
            }
            model.isSearching = true
            let r = await engine.search(q)
            guard !Task.isCancelled else { return }
            model.results = r
            model.searchedQuery = q
            model.isSearching = false
        }
    }

    private func highlighted(_ hit: SearchHit) -> AttributedString {
        var a = AttributedString(hit.snippet)
        if let r = hit.matchRange, r.lowerBound >= 0, r.upperBound <= hit.snippet.count {
            let lo = a.index(a.startIndex, offsetByCharacters: r.lowerBound)
            let hi = a.index(a.startIndex, offsetByCharacters: r.upperBound)
            a[lo..<hi].backgroundColor = .orange.opacity(0.35)
            a[lo..<hi].font = .callout.bold()
        }
        return a
    }
}

// MARK: - Appearance

struct AppearanceSheet: View {
    let isPDF: Bool
    let isComic: Bool
    let book: Book
    @State private var store = SettingsStore.shared
    @Environment(\.dismiss) private var dismiss

    /// This book's page cleanup; choosing one also makes it the default for books without their own.
    private var cleanup: Binding<PageCleanupSettings> {
        Binding(get: { book.pageCleanup ?? store.reader.pageCleanup },
                set: { book.pageCleanup = $0; store.reader.pageCleanup = $0 })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ScrollView(.horizontal) {
                        HStack(spacing: 14) {
                            ForEach(ReaderTheme.allCases) { t in
                                Button { store.reader.theme = t } label: {
                                    VStack(spacing: 6) {
                                        Circle()
                                            .fill(Color(hex: t == .custom ? store.reader.customBackground : t.backgroundHex))
                                            .overlay(Text("Aa").font(.callout.weight(.semibold))
                                                .foregroundStyle(Color(hex: t == .custom ? store.reader.customForeground : t.foregroundHex)))
                                            .overlay(Circle().strokeBorder(store.reader.theme == t ? Color.accentColor : .secondary.opacity(0.3),
                                                                           lineWidth: store.reader.theme == t ? 3 : 1))
                                            .frame(width: 48, height: 48)
                                        Text(t.title).font(.caption2)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .scrollIndicators(.hidden)
                    if store.reader.theme == .custom {
                        ColorPicker("Background", selection: hexBinding(\.customBackground), supportsOpacity: false)
                        ColorPicker("Text", selection: hexBinding(\.customForeground), supportsOpacity: false)
                    }
                    LabeledContent("Dimming") { Slider(value: $store.reader.dimLevel, in: 0...0.8) }
                } header: { Text("Theme") }

                if !isPDF && !isComic {
                    Section("Text") {
                        HStack {
                            Button { store.reader.fontSize = max(10, store.reader.fontSize - 1) } label: { Image(systemName: "textformat.size.smaller") }
                            Spacer()
                            Text("\(Int(store.reader.fontSize)) pt").monospacedDigit()
                            Spacer()
                            Button { store.reader.fontSize = min(48, store.reader.fontSize + 1) } label: { Image(systemName: "textformat.size.larger") }
                        }
                        .buttonStyle(.borderless)
                        .font(.title3)
                        Picker("Font", selection: $store.reader.fontID) {
                            ForEach(ReaderFont.all) { f in
                                Text(f.name).font(f.id == "publisher" ? .body : .custom(f.name, size: 16)).tag(f.id)
                            }
                        }
                        LabeledContent("Line spacing") { Slider(value: $store.reader.lineHeight, in: 1.0...2.4, step: 0.05) }
                        LabeledContent("Paragraph spacing") { Slider(value: $store.reader.paragraphSpacing, in: 0...1.5, step: 0.1) }
                        LabeledContent("First-line indent") { Slider(value: $store.reader.firstLineIndent, in: 0...3, step: 0.1) }
                        Toggle("Justify", isOn: $store.reader.justify)
                        Toggle("Hyphenation", isOn: $store.reader.hyphenate)
                        Toggle("Drop caps", isOn: $store.reader.dropCaps)
                        Toggle("Override publisher styles", isOn: $store.reader.overridePublisherStyles)
                    }
                    Section("Layout") {
                        Picker("Mode", selection: $store.reader.layout) {
                            ForEach(ReadingLayout.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        LabeledContent("Side margins") { Slider(value: $store.reader.horizontalMargin, in: 0...120, step: 2) }
                        LabeledContent("Top & bottom") { Slider(value: $store.reader.verticalMargin, in: 0...120, step: 2) }
                        Toggle("Right-to-left", isOn: $store.reader.forceRTL)
                    }
                    Section("Links") {
                        Toggle("Custom link color", isOn: $store.reader.useCustomLinkColor)
                        if store.reader.useCustomLinkColor {
                            ColorPicker("Link color", selection: hexBinding(\.linkColor), supportsOpacity: false)
                        }
                    }
                    Section {
                        NavigationLink("Custom CSS") { CustomCSSEditor(css: $store.reader.customCSS) }
                    }
                }
                if isPDF {
                    Section("PDF") {
                        Picker("Page layout", selection: $store.reader.pdfLayout) {
                            ForEach(PDFLayout.allCases) { Text($0.title).tag($0) }
                        }
                        Toggle("Horizontal scrolling", isOn: $store.reader.pdfHorizontal)
                        Toggle("Right-to-left", isOn: $store.reader.pdfRTL)
                        Toggle("Apply theme to pages", isOn: $store.reader.pdfApplyTheme)
                        Toggle("Page shadows", isOn: $store.reader.pdfPageShadows)
                    }
                }
                if isComic {
                    Section("Comics") { Toggle("Manga (right-to-left)", isOn: $store.reader.comicRTL) }
                }
                if isPDF || isComic {
                    Section {
                        Picker("Clean Up", selection: cleanup.mode) {
                            Text("Off").tag(PageCleanupMode.off)
                            Text("Whiten Paper").tag(PageCleanupMode.whitenPaper)
                            Text("Black & White Scan").tag(PageCleanupMode.blackAndWhite)
                        }
                        LabeledContent("Strength") {
                            HStack {
                                Slider(value: cleanup.strength, in: 0...1)
                                Text(cleanup.wrappedValue.strength, format: .percent.precision(.fractionLength(0)))
                                    .monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                            .disabled(cleanup.wrappedValue.mode == .off)
                    } header: {
                        Text("Pages")
                    } footer: {
                        Text("Whitens yellowed paper in scans while they are shown. The file is not changed.")
                    }
                }
                Section("Hands-Free") {
                    LabeledContent("Scroll speed") { Slider(value: $store.reader.autoScrollSpeed, in: 5...200) }
                    LabeledContent("Page interval") {
                        Stepper("\(Int(store.reader.autoPageInterval)) s", value: $store.reader.autoPageInterval, in: 3...180, step: 1)
                    }
                    Toggle("Tap zones turn pages", isOn: $store.reader.tapZones)
                    Toggle("Progress footer", isOn: $store.reader.showProgressFooter)
                    Toggle("Keep screen on", isOn: $store.reader.keepScreenOn)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Appearance")
            .inlineNavigationTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func hexBinding(_ key: WritableKeyPath<ReaderSettings, String>) -> Binding<Color> {
        Binding(get: { Color(hex: store.reader[keyPath: key]) }, set: { store.reader[keyPath: key] = $0.hexString })
    }
}

struct CustomCSSEditor: View {
    @Binding var css: String
    var body: some View {
        TextEditor(text: $css)
            .font(.system(.body, design: .monospaced))
            .autocorrectionDisabled()
            .padding(8)
            .navigationTitle("Custom CSS")
            .overlay(alignment: .topLeading) {
                if css.isEmpty {
                    Text("p { letter-spacing: .02em; }").font(.system(.body, design: .monospaced))
                        .foregroundStyle(.tertiary).padding(14).allowsHitTesting(false)
                }
            }
    }
}

// MARK: - Info, notes, dictionary

struct BookInfoSheet: View {
    let book: Book
    let fileURL: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(alignment: .top, spacing: 16) {
                        BookCoverView(book: book).frame(width: 90)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(book.title).font(.headline)
                            Text(book.displayAuthor).foregroundStyle(.secondary)
                            if let s = book.series { Text(s).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                Section {
                    LabeledContent("Format", value: book.format.displayName)
                    LabeledContent("Size", value: Formatters.fileSize(book.fileSize))
                    LabeledContent("Progress", value: Formatters.percent(book.progress))
                    if let l = book.language { LabeledContent("Language", value: Locale.current.localizedString(forIdentifier: l) ?? l) }
                    LabeledContent("Added", value: book.addedAt.formatted(date: .abbreviated, time: .omitted))
                    LabeledContent("File", value: book.fileName)
                }
                if let summary = book.summary, !summary.isEmpty {
                    Section("Description") { Text(summary).font(.callout) }
                }
                Section {
                    ShareLink(item: fileURL) { Label("Share File", systemImage: "square.and.arrow.up") }
                    #if os(macOS)
                    Button { PlatformActions.revealInFinder(fileURL) } label: { Label("Show in Finder", systemImage: "folder") }
                    #endif
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Book Info")
            .inlineNavigationTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct FootnoteSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView { Text(text).textSelection(.enabled).padding().frame(maxWidth: .infinity, alignment: .leading) }
                .navigationTitle("Note")
                .inlineNavigationTitle()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.fraction(0.35), .medium, .large])
    }
}

struct DictionarySheet: View {
    let term: String
    let language: String?
    @Environment(\.openURL) private var openURL

    var body: some View {
        #if os(iOS)
        DictionaryController(term: term).ignoresSafeArea()
        #else
        VStack(spacing: 12) {
            Text(term).font(.title2)
            Button("Open in Dictionary") { if let u = PlatformActions.lookUpURL(term) { openURL(u) } }
            Button("Wikipedia") { if let u = PlatformActions.wikipediaURL(term, language: language) { openURL(u) } }
        }
        .padding(40)
        #endif
    }
}

#if os(iOS)
private struct DictionaryController: UIViewControllerRepresentable {
    let term: String
    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController { UIReferenceLibraryViewController(term: term) }
    func updateUIViewController(_ vc: UIReferenceLibraryViewController, context: Context) {}
}
#endif
