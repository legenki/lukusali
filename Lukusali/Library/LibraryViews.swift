import SwiftUI
import SwiftData

enum LibrarySort: String, CaseIterable, Identifiable {
    case recent, added, title, author, progress, size
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .recent: "Recently Read"
        case .added: "Date Added"
        case .title: "Title"
        case .author: "Author"
        case .progress: "Progress"
        case .size: "File Size"
        }
    }
}

enum LibraryFilter: Hashable {
    case all, favorites, unread, reading, finished, format(BookFormat), tag(String)
}

struct LibraryView: View {
    @Query private var books: [Book]
    @State private var library = LibraryStore.shared
    @AppStorage("library.grid") private var grid = true
    @AppStorage("library.sort") private var sort: LibrarySort = .added
    @AppStorage("library.ascending") private var ascending = false
    @State private var filter: LibraryFilter = .all
    @State private var search = ""
    @State private var showImporter = false
    @State private var showSettings = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    var title: LocalizedStringKey = "Library"
    var fixedFilter: LibraryFilter?

    var body: some View {
        let items = filtered
        Group {
            if books.isEmpty {
                ContentUnavailableView {
                    Label("Your Library Is Empty", systemImage: "books.vertical")
                } description: {
                    Text("Import PDF, EPUB, FB2, MOBI, TXT, RTF, DOCX, HTML or CBZ files, add a folder, or download free books from a catalog.")
                } actions: {
                    Button("Import Books") { showImporter = true }.buttonStyle(.glassProminent)
                }
            } else if items.isEmpty {
                ContentUnavailableView.search(text: search)
            } else if grid {
                BookGrid(books: items)
            } else {
                BookList(books: items)
            }
        }
        .navigationTitle(title)
        .searchable(text: $search, prompt: "Title, author or tag")
        .refreshable { await library.scanAll() }
        .toolbar { toolbar }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: BookFormat.importableTypes, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { Task { _ = await library.importFiles(urls) } }
        }
        .onChange(of: library.showImporter) { _, v in if v { showImporter = true; library.showImporter = false } }
        .dropDestination(for: URL.self) { urls, _ in
            Task { _ = await library.importFiles(urls.filter(\.isFileURL)) }
            return true
        }
        .overlay(alignment: .bottom) {
            if library.isScanning {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(library.scanProgress.isEmpty ? String(localized: "Scanning…") : library.scanProgress)
                        .font(.caption).lineLimit(1)
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .glassEffect(.regular, in: .capsule)
                .padding()
            }
        }
        #if os(iOS)
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView().toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } }
                }
            }
            .modifier(RadarLinkingModifier())
        }
        #endif
        .alert("Error", isPresented: Binding(get: { library.lastError != nil }, set: { if !$0 { library.lastError = nil } })) {
            Button("OK") { library.lastError = nil }
        } message: { Text(library.lastError ?? "") }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        #if os(iOS)
        if sizeClass == .compact && fixedFilter == nil {
            ToolbarItem(placement: .topBarLeading) {
                Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
            }
        }
        #endif
        ToolbarItemGroup(placement: .primaryAction) {
            Button { showImporter = true } label: { Label("Import", systemImage: "plus") }
                .keyboardShortcut("o", modifiers: .command)
            Menu {
                Picker("View", selection: $grid) {
                    Label("Grid", systemImage: "square.grid.2x2").tag(true)
                    Label("List", systemImage: "list.bullet").tag(false)
                }
                Picker("Sort By", selection: $sort) {
                    ForEach(LibrarySort.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Ascending", isOn: $ascending)
                if fixedFilter == nil {
                    Picker("Show", selection: $filter) {
                        Text("All Books").tag(LibraryFilter.all)
                        Text("Favorites").tag(LibraryFilter.favorites)
                        Text("Not Started").tag(LibraryFilter.unread)
                        Text("Reading").tag(LibraryFilter.reading)
                        Text("Finished").tag(LibraryFilter.finished)
                        Divider()
                        ForEach(presentFormats, id: \.self) { f in Text(f.displayName).tag(LibraryFilter.format(f)) }
                        if !allTags.isEmpty {
                            Divider()
                            ForEach(allTags, id: \.self) { t in Text("#\(t)").tag(LibraryFilter.tag(t)) }
                        }
                    }
                }
                Divider()
                Button { Task { await library.scanAll() } } label: { Label("Rescan Library", systemImage: "arrow.clockwise") }
            } label: {
                Label("Options", systemImage: "line.3.horizontal.decrease")
            }
        }
    }

    private var presentFormats: [BookFormat] {
        let set = Set(books.map(\.format))
        return BookFormat.allCases.filter { set.contains($0) }
    }

    private var allTags: [String] { Array(Set(books.flatMap(\.tags))).sorted() }

    private var filtered: [Book] {
        var list = books
        switch fixedFilter ?? filter {
        case .all: break
        case .favorites: list = list.filter(\.isFavorite)
        case .unread: list = list.filter { $0.progress == 0 }
        case .reading: list = list.filter { $0.progress > 0 && !$0.isFinished }
        case .finished: list = list.filter(\.isFinished)
        case .format(let f): list = list.filter { $0.format == f }
        case .tag(let t): list = list.filter { $0.tags.contains(t) }
        }
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            list = list.filter {
                $0.title.localizedCaseInsensitiveContains(q) || $0.author.localizedCaseInsensitiveContains(q)
                    || $0.tags.contains { $0.localizedCaseInsensitiveContains(q) } || ($0.series?.localizedCaseInsensitiveContains(q) ?? false)
            }
        }
        list.sort { a, b in
            let r: Bool
            switch sort {
            case .recent: r = (a.lastOpenedAt ?? .distantPast) > (b.lastOpenedAt ?? .distantPast)
            case .added: r = a.addedAt > b.addedAt
            case .title: r = a.title.localizedStandardCompare(b.title) == .orderedAscending
            case .author: r = a.author.localizedStandardCompare(b.author) == .orderedAscending
            case .progress: r = a.progress > b.progress
            case .size: r = a.fileSize > b.fileSize
            }
            return ascending ? !r : r
        }
        return list
    }
}

// MARK: - Grid & list

struct BookGrid: View {
    let books: [Book]
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 180), spacing: 18, alignment: .top)], spacing: 26) {
                ForEach(books) { book in
                    BookGridCell(book: book)
                }
            }
            .padding()
        }
    }
}

struct BookList: View {
    let books: [Book]
    var body: some View {
        List(books) { book in
            BookRow(book: book)
        }
    }
}

struct BookGridCell: View {
    let book: Book
    var body: some View {
        Button { ReaderRouter.shared.open(book) } label: {
            VStack(alignment: .leading, spacing: 6) {
                BookCoverView(book: book)
                    .accessibilityHidden(true)
                    .overlay(alignment: .topTrailing) {
                        if book.isFavorite {
                            Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow)
                                .padding(5).glassEffect(.regular, in: .circle).padding(6)
                        }
                    }
                if book.progress > 0 {
                    ProgressView(value: book.progress).tint(book.isFinished ? .green : .accentColor)
                }
                Text(book.title).font(.footnote.weight(.semibold)).lineLimit(2)
                Text(book.displayAuthor).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { BookMenu(book: book) }
    }
}

struct BookRow: View {
    let book: Book
    var body: some View {
        Button { ReaderRouter.shared.open(book) } label: {
            HStack(spacing: 14) {
                BookCoverView(book: book).frame(width: 46).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(book.title).font(.body.weight(.medium)).lineLimit(2)
                    Text(book.displayAuthor).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    HStack(spacing: 6) {
                        Text(book.format.displayName)
                        Text("·")
                        Text(Formatters.fileSize(book.fileSize))
                        if book.progress > 0 { Text("·"); Text(Formatters.percent(book.progress)) }
                        if book.isFavorite { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                    }
                    .font(.caption).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { BookMenu(book: book) }
        .swipeActions(edge: .leading) {
            Button { book.isFavorite.toggle() } label: { Label("Favorite", systemImage: book.isFavorite ? "star.slash" : "star") }
                .tint(.yellow)
        }
    }
}

struct BookMenu: View {
    let book: Book
    @State private var showTags = false
    @State private var confirmDelete = false

    var body: some View {
        Button { ReaderRouter.shared.open(book) } label: { Label("Open", systemImage: "book") }
        Button { book.isFavorite.toggle() } label: {
            Label(book.isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: book.isFavorite ? "star.slash" : "star")
        }
        Button { book.isFinished.toggle(); if book.isFinished { book.progress = 1 } } label: {
            Label(book.isFinished ? "Mark as Unread" : "Mark as Finished", systemImage: book.isFinished ? "circle" : "checkmark.circle")
        }
        Menu {
            ForEach(LibraryStore.shared.allTags(), id: \.self) { tag in
                Button {
                    if book.tags.contains(tag) { book.tags.removeAll { $0 == tag } } else { book.tags.append(tag) }
                } label: {
                    Label(tag, systemImage: book.tags.contains(tag) ? "checkmark" : "tag")
                }
            }
            Divider()
            Button { TagPrompt.shared.book = book } label: { Label("New Tag…", systemImage: "plus") }
        } label: { Label("Tags", systemImage: "tag") }
        if let url = LibraryStore.shared.url(for: book) {
            ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
            #if os(macOS)
            Button { PlatformActions.revealInFinder(url) } label: { Label("Show in Finder", systemImage: "folder") }
            #endif
        }
        Divider()
        Button(role: .destructive) { LibraryStore.shared.delete(book, removeFile: false) } label: {
            Label("Remove from Library", systemImage: "minus.circle")
        }
        if book.folderID == nil {
            Button(role: .destructive) { LibraryStore.shared.delete(book, removeFile: true) } label: {
                Label("Delete File", systemImage: "trash")
            }
        }
    }
}

/// Shared prompt for creating a tag from a context menu.
@Observable
final class TagPrompt {
    static let shared = TagPrompt()
    var book: Book?
    var text = ""
}

struct TagPromptModifier: ViewModifier {
    @State private var prompt = TagPrompt.shared
    func body(content: Content) -> some View {
        content.alert("New Tag", isPresented: Binding(get: { prompt.book != nil }, set: { if !$0 { prompt.book = nil } })) {
            TextField("Tag", text: $prompt.text)
            Button("Add") {
                let t = prompt.text.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty, let b = prompt.book, !b.tags.contains(t) { b.tags.append(t) }
                prompt.text = ""
                prompt.book = nil
            }
            Button("Cancel", role: .cancel) { prompt.book = nil }
        }
    }
}

// MARK: - Cover

struct BookCoverView: View {
    let book: Book

    var body: some View {
        Color.clear
            .aspectRatio(0.68, contentMode: .fit)
            .overlay {
                if let img = CoverCache.shared.image(for: book.uid.uuidString, data: book.coverData) {
                    Image(decorative: img, scale: 1).resizable().scaledToFill()
                } else {
                    GeneratedCover(title: book.title, author: book.author, format: book.format)
                }
            }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.black.opacity(0.08)))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
    }
}

struct GeneratedCover: View {
    let title: String
    let author: String
    let format: BookFormat

    private var hue: Double {
        let h = title.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value }
        return Double(h % 360) / 360
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hue: hue, saturation: 0.45, brightness: 0.62),
                                    Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.38)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: format.symbol).font(.caption).opacity(0.8)
                Spacer()
                Text(title).font(.system(.subheadline, design: .serif).weight(.semibold)).lineLimit(5)
                Text(author).font(.caption2).opacity(0.8).lineLimit(2)
            }
            .foregroundStyle(.white)
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}
