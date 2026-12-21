import SwiftUI
import SwiftData
import UniformTypeIdentifiers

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
    case all, shelf(LibraryShelf), format(BookFormat), tag(String)
}

extension Book: ShelfBook {}

extension LibraryShelf {
    var title: LocalizedStringKey {
        switch self {
        case .continueReading: "Continue Reading"
        case .favorites: "Favorites"
        case .notStarted: "Not Started"
        case .finished: "Finished"
        }
    }
}

/// Import and Add Folder requests of one scene, so a request opens a picker only in the scene that made it.
@Observable
final class LibraryRequests {
    var showImporter = false
    var showFolderPicker = false
}

/// The Import Files and Add Folder pickers, attached once per scene root so a request opens exactly one picker.
struct LibraryImporters: ViewModifier {
    @State private var library = LibraryStore.shared
    @Environment(LibraryRequests.self) private var requests

    func body(content: Content) -> some View {
        @Bindable var requests = requests
        content
            .fileImporter(isPresented: $requests.showImporter, allowedContentTypes: BookFormat.importableTypes,
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { Task { _ = await library.importFiles(urls) } }
            }
            // A second file importer on the same view is ignored, so this one hangs off a background view.
            .background {
                Color.clear.fileImporter(isPresented: $requests.showFolderPicker, allowedContentTypes: [.folder]) { result in
                    if case .success(let url) = result { Task { await library.addFolder(url) } }
                }
            }
    }
}

struct LibraryView: View {
    @Query private var books: [Book]
    @State private var library = LibraryStore.shared
    @Environment(LibraryRequests.self) private var requests
    @AppStorage("library.grid") private var grid = true
    @AppStorage("library.sort") private var sort: LibrarySort = .added
    @AppStorage("library.ascending") private var ascending = false
    @State private var filter: LibraryFilter = .all
    @State private var search = ""
    @State private var showSettings = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    var title: LocalizedStringKey = "Library"
    /// Set when the view shows one shelf as a grid; that view has no shelves and no Filter control.
    var fixedFilter: LibraryFilter?

    private var query: String { search.trimmingCharacters(in: .whitespaces) }
    private var showsShelves: Bool { fixedFilter == nil && filter == .all && query.isEmpty }

    private var sectionTitle: Text {
        switch filter {
        case .all: Text("All Books")
        case .shelf(let shelf): Text(shelf.title)
        case .format(let format): Text(verbatim: format.displayName)
        case .tag(let tag): Text(verbatim: "#\(tag)")
        }
    }

    var body: some View {
        Group {
            if books.isEmpty {
                ContentUnavailableView {
                    Label("Your Library Is Empty", systemImage: "books.vertical")
                } description: {
                    Text("Import PDF, EPUB, FB2, MOBI, DjVu, TXT, RTF, DOCX, HTML or CBZ files, or add a folder.")
                } actions: {
                    Button("Import Books") { requests.showImporter = true }.buttonStyle(.glassProminent)
                    Button("Add Folder") { requests.showFolderPicker = true }.buttonStyle(.glass)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        if showsShelves { shelves }
                        allBooks(filtered)
                    }
                    .padding(.vertical)
                }
            }
        }
        .navigationTitle(title)
        .readingRoomBackground()
        .searchable(text: $search, prompt: "Title, author or tag")
        .refreshable { await library.scanAll() }
        .toolbar { toolbar }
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
    }

    // MARK: Shelves

    @ViewBuilder
    private var shelves: some View {
        #if os(iOS)
        TodayCard(compact: true).padding(.horizontal)
        #endif
        if let row = LibraryShelf.continueReading.row(from: books) {
            if sizeClass == .compact, let first = row.books.first {
                NowReadingCard(book: first, timeLeft: timeLeftText(first)).padding(.horizontal)
                if row.books.count > 1 {
                    shelfHeader(LibraryShelf.continueReading, total: row.total - 1)
                    ShelfScroller(books: Array(row.books.dropFirst())) { BookGridCell(book: $0, open: true).frame(width: 110) }
                    ShelfLedge().padding(.horizontal)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    shelfHeader(LibraryShelf.continueReading, total: row.total)
                    ShelfScroller(books: row.books) { ContinueReadingCard(book: $0, timeLeft: timeLeftText($0)) }
                    ShelfLedge().padding(.horizontal)
                }
            }
        }
        ForEach([LibraryShelf.favorites, .notStarted, .finished]) { shelf in
            if let row = shelf.row(from: books) {
                VStack(alignment: .leading, spacing: 10) {
                    shelfHeader(shelf, total: row.total)
                    ShelfScroller(books: row.books) { BookGridCell(book: $0).frame(width: 110) }
                    ShelfLedge().padding(.horizontal)
                }
            }
        }
    }

    /// A shelf title, its count and "See All", opening the whole shelf.
    private func shelfHeader(_ shelf: LibraryShelf, total: Int) -> some View {
        NavigationLink {
            LibraryView(title: shelf.title, fixedFilter: .shelf(shelf))
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(shelf.title).font(.title2.bold())
                Text("\(total)").font(.title3).foregroundStyle(.secondary)
                Spacer()
                Text("See All").font(.subheadline.weight(.medium)).foregroundStyle(ReadingRoom.accent)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
    }

    // MARK: All Books

    private func allBooks(_ items: [Book]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if fixedFilter == nil { sectionTitle.font(.title2.bold()) }
                Spacer()
                controls
            }
            .padding(.horizontal)
            if items.isEmpty {
                Group {
                    if query.isEmpty {
                        ContentUnavailableView("No Books", systemImage: "line.3.horizontal.decrease",
                                               description: Text("No books match this filter."))
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
            } else if grid {
                BookGridContent(books: items).padding(.horizontal)
            } else {
                BookListContent(books: items)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Sort By", selection: $sort) {
                    ForEach(LibrarySort.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Ascending", isOn: $ascending)
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
            if fixedFilter == nil {
                Menu {
                    Picker("Show", selection: $filter) {
                        Text("All Books").tag(LibraryFilter.all)
                        ForEach(LibraryShelf.allCases) { Text($0.title).tag(LibraryFilter.shelf($0)) }
                        Divider()
                        ForEach(presentFormats, id: \.self) { f in Text(f.displayName).tag(LibraryFilter.format(f)) }
                        if !allTags.isEmpty {
                            Divider()
                            ForEach(allTags, id: \.self) { t in Text("#\(t)").tag(LibraryFilter.tag(t)) }
                        }
                    }
                } label: {
                    Label("Filter", systemImage: filter == .all ? "line.3.horizontal.decrease.circle"
                                                                : "line.3.horizontal.decrease.circle.fill")
                }
            }
            Picker("View", selection: $grid) {
                Label("Grid", systemImage: "square.grid.2x2").tag(true)
                Label("List", systemImage: "list.bullet").tag(false)
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }
        .labelStyle(.iconOnly)
        .menuIndicator(.hidden)
        .buttonStyle(.glass)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        #if os(iOS)
        if sizeClass == .compact && fixedFilter == nil {
            ToolbarItem(placement: .topBarLeading) {
                Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
            }
        }
        #endif
        if fixedFilter == nil {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { requests.showImporter = true } label: { Label("Import Files…", systemImage: "doc.badge.plus") }
                    Button { requests.showFolderPicker = true } label: { Label("Add Folder…", systemImage: "folder.badge.plus") }
                } label: {
                    Label("Add", systemImage: "plus")
                }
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
        case .shelf(let shelf): list = list.filter { shelf.contains($0) }
        case .format(let f): list = list.filter { $0.format == f }
        case .tag(let t): list = list.filter { $0.tags.contains(t) }
        }
        if !query.isEmpty {
            list = list.filter {
                $0.title.localizedCaseInsensitiveContains(query) || $0.author.localizedCaseInsensitiveContains(query)
                    || $0.tags.contains { $0.localizedCaseInsensitiveContains(query) } || ($0.series?.localizedCaseInsensitiveContains(query) ?? false)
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

/// A horizontal row of books on a shelf.
struct ShelfScroller<Cell: View>: View {
    let books: [Book]
    @ViewBuilder let cell: (Book) -> Cell

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 16) {
                ForEach(books) { cell($0) }
            }
            .padding(.horizontal)
        }
        .scrollIndicators(.hidden)
    }
}

/// The cover grid, without its own scroll view, for the Library's single scroll view.
struct BookGridContent: View {
    let books: [Book]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 180), spacing: 18, alignment: .top)], spacing: 26) {
            ForEach(books) { BookGridCell(book: $0) }
        }
    }
}

/// The list layout, without its own scroll view, for the Library's single scroll view.
struct BookListContent: View {
    let books: [Book]
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(books) { book in
                BookRow(book: book).padding(.horizontal).padding(.vertical, 8)
                Divider().padding(.leading, 76)
            }
        }
    }
}

/// A thin progress bar in the amber gradient.
struct ReadingProgressBar: View {
    let progress: Double
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(ReadingRoom.text.opacity(0.12))
                Capsule().fill(ReadingRoom.accentGradient)
                    .frame(width: proxy.size.width * min(1, max(0, progress)))
            }
        }
        .frame(height: 4)
        .accessibilityElement()
        .accessibilityValue(Text(Formatters.percent(progress)))
    }
}

/// A book in progress on the Mac and iPad Continue Reading row.
struct ContinueReadingCard: View {
    let book: Book
    /// "3 h 10 min left", once a reading speed is known (Task 10).
    var timeLeft: String? = nil

    var body: some View {
        Button { ReaderRouter.shared.open(book) } label: {
            HStack(alignment: .center, spacing: 14) {
                BookCoverView(book: book, open: true).frame(width: 66).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(book.title).font(.headline).lineLimit(2)
                    Text(book.displayAuthor).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 6)
                    if let note = book.positionNote, !note.isEmpty {
                        Text(note).font(.caption.weight(.medium)).foregroundStyle(ReadingRoom.accent).lineLimit(1)
                    }
                    ReadingProgressBar(progress: book.progress)
                    Text(progressLine).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                .frame(width: 170, alignment: .leading)
            }
            .padding(14)
            .readingRoomCard(radius: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { BookMenu(book: book) }
    }

    private var progressLine: String {
        let percent = Formatters.percent(book.progress)
        guard let timeLeft else { return percent }
        return "\(percent) · \(timeLeft)"
    }
}

/// The iPhone's one large card for the most recently opened book in progress.
struct NowReadingCard: View {
    let book: Book
    var timeLeft: String? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            BookCoverView(book: book, open: true).frame(width: 84).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("NOW READING").font(.caption2.weight(.semibold)).foregroundStyle(ReadingRoom.accent)
                Text(book.title).font(.title3.weight(.semibold)).lineLimit(2)
                Text(book.displayAuthor).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
                ReadingProgressBar(progress: book.progress)
                Text(timeLeft.map { "\(Formatters.percent(book.progress)) · \($0)" } ?? Formatters.percent(book.progress))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Button { ReaderRouter.shared.open(book) } label: {
                    Text("Resume").font(.subheadline.weight(.semibold)).foregroundStyle(Color(light: 0x1A140F, dark: 0x1A140F))
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background(ReadingRoom.accentGradient, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .readingRoomCard(radius: 26)
        .contextMenu { BookMenu(book: book) }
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
    var open: Bool = false
    var body: some View {
        Button { ReaderRouter.shared.open(book) } label: {
            VStack(alignment: .leading, spacing: 6) {
                BookCoverView(book: book, open: open)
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
        Button { book.isFinished.toggle(); book.progress = book.isFinished ? 1 : 0 } label: {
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
