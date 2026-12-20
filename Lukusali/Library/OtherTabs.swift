import SwiftUI
import UniformTypeIdentifiers
import SwiftData

// MARK: - Recent

struct RecentView: View {
    @Query(filter: #Predicate<Book> { $0.lastOpenedAt != nil }, sort: \Book.lastOpenedAt, order: .reverse)
    private var books: [Book]

    var body: some View {
        Group {
            if books.isEmpty {
                ContentUnavailableView("Nothing Read Yet", systemImage: "clock", description: Text("Books you open appear here with their progress."))
            } else {
                List {
                    if let current = books.first {
                        Section("Continue Reading") {
                            Button { ReaderRouter.shared.open(current) } label: {
                                HStack(spacing: 16) {
                                    BookCoverView(book: current).frame(width: 84)
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(current.title).font(.headline).lineLimit(3)
                                        Text(current.displayAuthor).foregroundStyle(.secondary)
                                        ProgressView(value: current.progress)
                                        Text("\(Formatters.percent(current.progress)) read").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu { BookMenu(book: current) }
                        }
                    }
                    Section("History") {
                        ForEach(books.dropFirst()) { book in
                            BookRow(book: book)
                                .swipeActions(edge: .trailing) {
                                    Button("Clear") { book.lastOpenedAt = nil }.tint(.gray)
                                }
                        }
                    }
                }
            }
        }
        .navigationTitle("Recent")
    }
}

// MARK: - Favorites & tags

struct FavoritesView: View {
    @Query(sort: \Book.title) private var books: [Book]

    var body: some View {
        let favorites = books.filter(\.isFavorite)
        let tags = Array(Set(books.flatMap(\.tags))).sorted()
        List {
            Section("Favorites") {
                if favorites.isEmpty {
                    Text("Mark books with a star to see them here.").foregroundStyle(.secondary)
                }
                ForEach(favorites) { BookRow(book: $0) }
            }
            ForEach(tags, id: \.self) { tag in
                Section {
                    ForEach(books.filter { $0.tags.contains(tag) }) { BookRow(book: $0) }
                } header: { Label(tag, systemImage: "tag") }
            }
        }
        .navigationTitle("Favorites & Tags")
    }
}

// MARK: - Bookmarks & highlights across the library

struct AnnotationsView: View {
    @Query(sort: \BookmarkItem.createdAt, order: .reverse) private var bookmarks: [BookmarkItem]
    @Query(sort: \HighlightItem.createdAt, order: .reverse) private var highlights: [HighlightItem]
    @Environment(\.modelContext) private var context
    @State private var mode = 0
    @State private var editing: HighlightItem?

    var body: some View {
        Group {
            if mode == 0 {
                if bookmarks.isEmpty {
                    ContentUnavailableView("No Bookmarks", systemImage: "bookmark")
                } else {
                    List {
                        ForEach(groupedBookmarks, id: \.0.uid) { book, items in
                            Section(book.title) {
                                ForEach(items) { b in
                                    Button { ReaderRouter.shared.open(book, at: b.locator) } label: {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(b.title)
                                            Text("\(Formatters.percent(b.progress)) · \(b.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .swipeActions { Button("Delete", role: .destructive) { context.delete(b) } }
                                }
                            }
                        }
                    }
                }
            } else {
                if highlights.isEmpty {
                    ContentUnavailableView("No Highlights", systemImage: "highlighter")
                } else {
                    List {
                        ForEach(groupedHighlights, id: \.0.uid) { book, items in
                            Section(book.title) {
                                ForEach(items) { h in
                                    Button { ReaderRouter.shared.open(book, at: h.locator) } label: {
                                        HStack(alignment: .top, spacing: 10) {
                                            RoundedRectangle(cornerRadius: 2).fill(h.color.swatch).frame(width: 4)
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(h.text).lineLimit(5)
                                                if !h.note.isEmpty { Text(h.note).font(.callout).foregroundStyle(.secondary) }
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button { editing = h } label: { Label("Edit Note", systemImage: "square.and.pencil") }
                                        Button { PlatformActions.copy(h.text) } label: { Label("Copy", systemImage: "doc.on.doc") }
                                        Button(role: .destructive) { context.delete(h) } label: { Label("Delete", systemImage: "trash") }
                                    }
                                    .swipeActions { Button("Delete", role: .destructive) { context.delete(h) } }
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Bookmarks")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Kind", selection: $mode) {
                    Text("Bookmarks").tag(0)
                    Text("Highlights").tag(1)
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: exportText, preview: SharePreview("Highlights")) {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .disabled(highlights.isEmpty)
            }
        }
        .sheet(item: $editing) { h in NoteEditor(highlight: h) }
    }

    private var groupedBookmarks: [(Book, [BookmarkItem])] {
        let dict = Dictionary(grouping: bookmarks.filter { $0.book != nil }) { $0.book!.uid }
        return dict.values.compactMap { items in items.first?.book.map { ($0, items) } }
            .sorted { $0.0.title < $1.0.title }
    }

    private var groupedHighlights: [(Book, [HighlightItem])] {
        let dict = Dictionary(grouping: highlights.filter { $0.book != nil }) { $0.book!.uid }
        return dict.values.compactMap { items in items.first?.book.map { ($0, items) } }
            .sorted { $0.0.title < $1.0.title }
    }

    private var exportText: String {
        groupedHighlights.map { book, items in
            "# \(book.title)\n\(book.author)\n\n" + items.map { h in
                "> \(h.text)" + (h.note.isEmpty ? "" : "\n\n\(h.note)")
            }.joined(separator: "\n\n")
        }.joined(separator: "\n\n---\n\n")
    }
}

struct NoteEditor: View {
    @Bindable var highlight: HighlightItem
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section { Text(highlight.text).foregroundStyle(.secondary) }
                Section("Note") { TextEditor(text: $highlight.note).frame(minHeight: 140) }
                Section("Color") {
                    Picker("Color", selection: $highlight.colorRaw) {
                        ForEach(HighlightColor.allCases) { Text($0.rawValue.capitalized).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Note")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: - Global search

struct GlobalSearchView: View {
    @Query(sort: \Book.title) private var books: [Book]
    @Query private var highlights: [HighlightItem]
    @State private var text = ""

    var body: some View {
        let q = text.trimmingCharacters(in: .whitespaces)
        List {
            if q.isEmpty {
                Section("Formats") {
                    ForEach(BookFormat.allCases) { f in
                        let count = books.filter { $0.format == f }.count
                        if count > 0 {
                            NavigationLink {
                                BookList(books: books.filter { $0.format == f }).navigationTitle(f.displayName)
                            } label: {
                                LabeledContent { Text("\(count)") } label: { Label(f.displayName, systemImage: f.symbol) }
                            }
                        }
                    }
                }
                let authors = Dictionary(grouping: books.filter { !$0.author.isEmpty }, by: \.author)
                if !authors.isEmpty {
                    Section("Authors") {
                        ForEach(authors.keys.sorted(), id: \.self) { a in
                            NavigationLink {
                                BookList(books: authors[a] ?? []).navigationTitle(a)
                            } label: {
                                LabeledContent(a) { Text("\(authors[a]?.count ?? 0)") }
                            }
                        }
                    }
                }
            } else {
                let matches = books.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.author.localizedCaseInsensitiveContains(q) || $0.tags.contains { $0.localizedCaseInsensitiveContains(q) } }
                if !matches.isEmpty {
                    Section("Books") { ForEach(matches) { BookRow(book: $0) } }
                }
                let hl = highlights.filter { $0.text.localizedCaseInsensitiveContains(q) || $0.note.localizedCaseInsensitiveContains(q) }
                if !hl.isEmpty {
                    Section("Highlights") {
                        ForEach(hl) { h in
                            Button { if let b = h.book { ReaderRouter.shared.open(b, at: h.locator) } } label: {
                                VStack(alignment: .leading) {
                                    Text(h.text).lineLimit(3)
                                    Text(h.book?.title ?? "").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if matches.isEmpty && hl.isEmpty { ContentUnavailableView.search(text: q) }
            }
        }
        .navigationTitle("Search")
        .searchable(text: $text, prompt: "Books, authors, highlights")
    }
}

// MARK: - Folders

struct FoldersView: View {
    @Query(sort: \WatchedFolder.name) private var folders: [WatchedFolder]
    @State private var library = LibraryStore.shared
    @State private var showPicker = false

    var body: some View {
        List {
            Section {
                NavigationLink {
                    FolderBrowserView(url: LibraryStore.libraryRoot, folderID: nil, title: String(localized: "On This Device"))
                } label: {
                    Label("On This Device", systemImage: "iphone")
                }
            } footer: {
                #if os(iOS)
                Text("Books copied into the Lukusali folder in the Files app are added automatically.")
                #else
                Text("Imported books are stored in the app's library folder.")
                #endif
            }
            Section("Watched Folders") {
                ForEach(folders) { folder in
                    NavigationLink {
                        if let url = library.folderURL(folder) {
                            FolderBrowserView(url: url, folderID: folder.uid, title: folder.name)
                        } else {
                            ContentUnavailableView("Folder Unavailable", systemImage: "folder.badge.questionmark")
                        }
                    } label: {
                        VStack(alignment: .leading) {
                            Label(folder.name, systemImage: "folder")
                            if let d = folder.lastScan {
                                Text("Scanned \(d.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .swipeActions { Button("Remove", role: .destructive) { library.removeFolder(folder) } }
                    .contextMenu {
                        Button { Task { await library.scan(folder: folder) } } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                        Button(role: .destructive) { library.removeFolder(folder) } label: { Label("Remove", systemImage: "trash") }
                    }
                }
                Button { showPicker = true } label: { Label("Add Folder…", systemImage: "folder.badge.plus") }
            }
        }
        .navigationTitle("Folders")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await library.scanAll() } } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                    .disabled(library.isScanning)
            }
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { Task { await library.addFolder(url) } }
        }
        .onChange(of: library.showFolderPicker) { _, v in if v { showPicker = true; library.showFolderPicker = false } }
    }
}

struct FolderBrowserView: View {
    let url: URL
    let folderID: UUID?
    let title: String
    @Query private var books: [Book]
    @State private var entries: [URL] = []

    var body: some View {
        List {
            ForEach(entries, id: \.self) { item in
                if item.hasDirectoryPath {
                    NavigationLink {
                        FolderBrowserView(url: item, folderID: folderID, title: item.lastPathComponent)
                    } label: { Label(item.lastPathComponent, systemImage: "folder") }
                } else if let book = book(for: item) {
                    BookRow(book: book)
                } else {
                    Button {
                        Task {
                            if folderID == nil { _ = await LibraryStore.shared.importFiles([item]) }
                            else if let f = try? LibraryStore.shared.context.fetch(FetchDescriptor<WatchedFolder>()).first(where: { $0.uid == folderID }) {
                                await LibraryStore.shared.scan(folder: f)
                            }
                        }
                    } label: {
                        Label(item.lastPathComponent, systemImage: "doc.badge.plus")
                    }
                }
            }
        }
        .overlay { if entries.isEmpty { ContentUnavailableView("Empty Folder", systemImage: "folder") } }
        .navigationTitle(title)
        .task { load() }
        .refreshable { load() }
    }

    private func load() {
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        entries = items.filter { u in
            let isDir = (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir { return !["Recordings", "Inbox"].contains(u.lastPathComponent) }
            return BookFormat.isSupported(u)
        }
        .map { u in
            let isDir = (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return isDir ? URL(filePath: u.path, directoryHint: .isDirectory) : u
        }
        .sorted { ($0.hasDirectoryPath ? 0 : 1, $0.lastPathComponent.localizedLowercase) < ($1.hasDirectoryPath ? 0 : 1, $1.lastPathComponent.localizedLowercase) }
    }

    private func book(for item: URL) -> Book? {
        let root = folderID == nil ? LibraryStore.libraryRoot : (LibraryStore.shared.folderURL(id: folderID!) ?? url)
        let p = item.standardizedFileURL.path, r = root.standardizedFileURL.path
        guard p.hasPrefix(r) else { return nil }
        let rel = String(p.dropFirst(r.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return books.first { $0.folderID == folderID && $0.relativePath == rel }
    }
}
