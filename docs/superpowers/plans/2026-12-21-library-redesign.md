# Library Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The Library shows shelves by reading state above the full grid, the same four tabs (Library, Notes, Devices, Search) appear on every device, and the OPDS catalogs are gone.

**Architecture:** A small pure type, `LibraryShelf`, decides which books sit on each shelf and in what order. It is generic over a `ShelfBook` protocol, so the non-hosted `RadarKitTests` bundle can compile and test the file without the app. `LibraryView` becomes one vertical `ScrollView`: shelves, then an "All Books" section with Sort, Filter and View controls. The import and folder pickers move to one root-level modifier, so pushed shelf grids never open a second picker. The OPDS code is deleted; the `OPDSCatalog` model stays in the SwiftData schema, and its rows and Keychain logins are deleted once.

**Tech Stack:** Swift 6, SwiftUI (iOS/macOS 26, Liquid Glass), SwiftData, XcodeGen (`project.yml`), Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-21-library-redesign-design.md`

## Global Constraints

- The app module defaults to MainActor isolation (`SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor`); `RadarKitTests` defaults to nonisolated. Code compiled into both must be marked `nonisolated`.
- Build iOS and macOS with no errors and no new Swift 6 warnings.
- The macOS build needs a development team, passed only on the command line and never committed: `T=$(cat /private/tmp/claude-501/s/502102471339/scratchpad/team)` and then `DEVELOPMENT_TEAM="$T" -allowProvisioningUpdates`.
- Run only the RadarKit tests (not hosted). Do not run hosted app tests, and do not add any: they would run inside the app, which uses the person's real library container.
- Never launch the app; it is run only when the person asks.
- `@AppStorage` keys `library.grid`, `library.sort` and `library.ascending` keep their names.
- Shelves, in order: Continue Reading (`progress > 0 && !isFinished`, `lastOpenedAt` newest first); Favorites (`isFavorite`, `lastOpenedAt` newest first, never-opened books last, newest `addedAt` first); Not Started (`progress == 0 && !isFinished`, `addedAt` newest first); Finished (`isFinished`, `lastOpenedAt` newest first, never-opened books last).
- A shelf shows at most 20 books. It is hidden when it is empty or when it holds every book in the library.
- Tabs, in order, on every platform: Library (`books.vertical`), Notes (`note.text`), Devices (`laptopcomputer.and.iphone`), Search (`role: .search`). On iPad and Mac also a "Sources" section with Folders. On iPad also the Settings item.
- Keep `com.apple.security.network.client` on Mac (the radar needs it). Keep `Vendor/djvulibre` untouched.
- Copyrighted books the person owns are never shown or published; screenshots use public-domain books only.

Commands used below:

```bash
# Tests (RadarKitTests only)
cd /Users/andy/Documents/GitHub/lukusali && T=$(cat /private/tmp/claude-501/s/502102471339/scratchpad/team) && xcodegen -q && xcodebuild test -project Lukusali.xcodeproj -scheme Lukusali-macOS -destination 'platform=macOS' -only-testing:RadarKitTests DEVELOPMENT_TEAM="$T" -allowProvisioningUpdates 2>&1 | grep -E "error:|warning:.*Lukusali/|passed|failed|TEST (SUCCEEDED|FAILED)" | tail -40
```

```bash
# Builds
cd /Users/andy/Documents/GitHub/lukusali && T=$(cat /private/tmp/claude-501/s/502102471339/scratchpad/team) && xcodegen -q && xcodebuild build -project Lukusali.xcodeproj -scheme Lukusali-macOS -destination 'platform=macOS' DEVELOPMENT_TEAM="$T" -allowProvisioningUpdates 2>&1 | grep -E "error:|warning:.*Lukusali/" ; echo "mac exit ${pipestatus[1]}" && xcodebuild build -project Lukusali.xcodeproj -scheme Lukusali-iOS -destination 'generic/platform=iOS Simulator' 2>&1 | grep -E "error:|warning:.*Lukusali/" ; echo "ios exit ${pipestatus[1]}"
```

Both builds pass when each prints `exit 0` and no `error:` lines. Compare any `warning:` lines with the same command on the commit before the task; there must be no new ones.

---

### Task 1: `LibraryShelf` (shelf rules)

**Files:**
- Create: `Lukusali/Library/LibraryShelf.swift`
- Create: `Tests/RadarKitTests/LibraryShelfTests.swift`
- Modify: `project.yml` (RadarKitTests sources)

**Interfaces:**
- Produces: `nonisolated protocol ShelfBook` (`progress: Double`, `isFinished: Bool`, `isFavorite: Bool`, `addedAt: Date`, `lastOpenedAt: Date?`); `nonisolated enum LibraryShelf: String, CaseIterable, Identifiable, Sendable { case continueReading, favorites, notStarted, finished }` with `static let limit = 20`, `func contains(_:) -> Bool`, `func books<B: ShelfBook>(from: [B]) -> [B]`, `func row<B: ShelfBook>(from: [B]) -> LibraryShelf.Row<B>?`, and `struct Row<B> { let books: [B]; let total: Int }`. Task 3 makes `Book` conform and adds `title`.

- [ ] **Step 1: Compile the shelf file into the test bundle**

In `project.yml`, change the `RadarKitTests` sources to:

```yaml
    sources:
      - path: Tests/RadarKitTests
      # Pure library logic, tested here because the hosted app tests touch the real library.
      - path: Lukusali/Library/LibraryShelf.swift
```

- [ ] **Step 2: Write the failing tests**

Create `Tests/RadarKitTests/LibraryShelfTests.swift`:

```swift
import Foundation
import Testing

private struct FakeBook: ShelfBook {
    var name: String
    var progress: Double = 0
    var isFinished = false
    var isFavorite = false
    var addedAt: Date = day(0)
    var lastOpenedAt: Date? = nil
}

private func day(_ n: Int) -> Date { Date(timeIntervalSince1970: Double(n) * 86_400) }

@Suite struct LibraryShelfTests {
    @Test func continueReadingHoldsStartedUnfinishedBooksNewestOpenedFirst() {
        let older = FakeBook(name: "older", progress: 0.3, lastOpenedAt: day(1))
        let newer = FakeBook(name: "newer", progress: 0.6, lastOpenedAt: day(3))
        let done = FakeBook(name: "done", progress: 1, isFinished: true, lastOpenedAt: day(5))
        let fresh = FakeBook(name: "fresh")
        #expect(LibraryShelf.continueReading.books(from: [older, newer, done, fresh]).map(\.name) == ["newer", "older"])
    }

    @Test func favoritesPutNeverOpenedBooksLastNewestAddedFirst() {
        let opened = FakeBook(name: "opened", isFavorite: true, addedAt: day(1), lastOpenedAt: day(2))
        let openedLater = FakeBook(name: "openedLater", isFavorite: true, addedAt: day(1), lastOpenedAt: day(4))
        let addedEarly = FakeBook(name: "addedEarly", isFavorite: true, addedAt: day(1))
        let addedLate = FakeBook(name: "addedLate", isFavorite: true, addedAt: day(9))
        let plain = FakeBook(name: "plain", lastOpenedAt: day(8))
        #expect(LibraryShelf.favorites.books(from: [addedEarly, opened, plain, addedLate, openedLater]).map(\.name)
                == ["openedLater", "opened", "addedLate", "addedEarly"])
    }

    @Test func notStartedHoldsUnopenedUnfinishedBooksNewestAddedFirst() {
        let early = FakeBook(name: "early", addedAt: day(1))
        let late = FakeBook(name: "late", addedAt: day(5))
        let started = FakeBook(name: "started", progress: 0.1, addedAt: day(9))
        let finishedUnread = FakeBook(name: "finishedUnread", isFinished: true, addedAt: day(9))
        #expect(LibraryShelf.notStarted.books(from: [early, started, late, finishedUnread]).map(\.name) == ["late", "early"])
    }

    @Test func finishedPutsNeverOpenedBooksLast() {
        let never = FakeBook(name: "never", progress: 1, isFinished: true, addedAt: day(9))
        let read = FakeBook(name: "read", progress: 1, isFinished: true, lastOpenedAt: day(1))
        let readLater = FakeBook(name: "readLater", progress: 1, isFinished: true, lastOpenedAt: day(3))
        let reading = FakeBook(name: "reading", progress: 0.5, lastOpenedAt: day(7))
        #expect(LibraryShelf.finished.books(from: [never, read, reading, readLater]).map(\.name) == ["readLater", "read", "never"])
    }

    @Test func emptyShelfHasNoRow() {
        let books = [FakeBook(name: "a"), FakeBook(name: "b")]
        #expect(LibraryShelf.finished.row(from: books) == nil)
    }

    @Test func shelfHoldingEveryBookHasNoRow() {
        let books = [FakeBook(name: "a", addedAt: day(1)), FakeBook(name: "b", addedAt: day(2))]
        #expect(LibraryShelf.notStarted.row(from: books) == nil)
    }

    @Test func rowShowsAtMostTwentyBooksAndCountsThemAll() throws {
        let unread = (0..<25).map { FakeBook(name: "u\($0)", addedAt: day($0)) }
        let reading = FakeBook(name: "reading", progress: 0.5, lastOpenedAt: day(1))
        let row = try #require(LibraryShelf.notStarted.row(from: unread + [reading]))
        #expect(row.total == 25)
        #expect(row.books.count == LibraryShelf.limit)
        #expect(row.books.first?.name == "u24")
    }
}
```

- [ ] **Step 3: Run the tests to see them fail**

Run the test command from Global Constraints. Expected: build errors such as `cannot find type 'ShelfBook' in scope`.

- [ ] **Step 4: Write `LibraryShelf`**

Create `Lukusali/Library/LibraryShelf.swift`:

```swift
import Foundation

/// What a shelf needs to know about a book. `Book` conforms in the app; the tests use a plain struct.
nonisolated protocol ShelfBook {
    var progress: Double { get }
    var isFinished: Bool { get }
    var isFavorite: Bool { get }
    var addedAt: Date { get }
    var lastOpenedAt: Date? { get }
}

/// The Library's shelves: which books each one holds and in what order.
nonisolated enum LibraryShelf: String, CaseIterable, Identifiable, Sendable {
    case continueReading, favorites, notStarted, finished

    var id: String { rawValue }

    /// The most books a shelf row shows; its header leads to the rest.
    static let limit = 20

    /// The books a shelf row shows, and how many the shelf holds in all.
    struct Row<B> {
        let books: [B]
        let total: Int
    }

    func contains(_ book: some ShelfBook) -> Bool {
        switch self {
        case .continueReading: book.progress > 0 && !book.isFinished
        case .favorites: book.isFavorite
        case .notStarted: book.progress == 0 && !book.isFinished
        case .finished: book.isFinished
        }
    }

    /// Every book on this shelf, in shelf order.
    func books<B: ShelfBook>(from all: [B]) -> [B] {
        let members = all.filter { contains($0) }
        switch self {
        case .notStarted: return members.sorted { $0.addedAt > $1.addedAt }
        case .continueReading, .favorites, .finished: return members.sorted(by: Self.openedFirst)
        }
    }

    /// The shelf's row, or nil when the shelf is hidden: it is empty, or it holds every book
    /// in the library and would only repeat the grid below.
    func row<B: ShelfBook>(from all: [B]) -> Row<B>? {
        let members = books(from: all)
        guard !members.isEmpty, members.count < all.count else { return nil }
        return Row(books: Array(members.prefix(Self.limit)), total: members.count)
    }

    /// Opened books by `lastOpenedAt`, newest first; then never-opened books by `addedAt`, newest first.
    private static func openedFirst<B: ShelfBook>(_ a: B, _ b: B) -> Bool {
        switch (a.lastOpenedAt, b.lastOpenedAt) {
        case let (x?, y?): x > y
        case (.some, nil): true
        case (nil, .some): false
        case (nil, nil): a.addedAt > b.addedAt
        }
    }
}
```

- [ ] **Step 5: Run the tests to see them pass**

Run the test command. Expected: `Test run with 57 tests in 7 suites passed` (50 radar tests plus these 7).

- [ ] **Step 6: Build both apps**

Run the build command. Expected: `mac exit 0`, `ios exit 0`, no errors.

- [ ] **Step 7: Commit**

```bash
git add project.yml Lukusali/Library/LibraryShelf.swift Tests/RadarKitTests/LibraryShelfTests.swift
git commit -m "Add the library shelf rules"
```

---

### Task 2: Four tabs on every device

**Files:**
- Modify: `Lukusali/App/RootView.swift`
- Modify: `Lukusali/Library/OtherTabs.swift` (delete `RecentView` and `FavoritesView`; retitle `AnnotationsView`)
- Modify: `Lukusali/Settings/SettingsView.swift` (remove the Devices link)

**Interfaces:**
- Produces: `enum AppTab: String, Hashable { case library, notes, devices, folders, settings, search }`.
- `CatalogsView` still exists after this task; Task 4 deletes it.

- [ ] **Step 1: Replace `AppTab` and the tab list in `RootView.swift`**

Replace the `AppTab` enum with:

```swift
/// A stored `root.tab` value that no longer decodes (a removed tab) falls back to Library.
enum AppTab: String, Hashable {
    case library, notes, devices, folders, settings, search
}
```

Replace the comment above `isCompact` with `/// iPhone has no sidebar: Folders and Settings are reached from the Library instead.`

Replace everything from `TabView(selection: $selection) {` up to and including the closing `}` of the Search tab with:

```swift
        TabView(selection: $selection) {
            Tab("Library", systemImage: "books.vertical", value: AppTab.library) {
                NavigationStack { LibraryView() }
            }
            .customizationID("library")

            Tab("Notes", systemImage: "note.text", value: AppTab.notes) {
                NavigationStack { AnnotationsView() }
            }
            .customizationID("notes")

            Tab("Devices", systemImage: "laptopcomputer.and.iphone", value: AppTab.devices) {
                NavigationStack { DevicesView() }
            }
            .customizationID("devices")

            if !isCompact {
                TabSection("Sources") {
                    Tab("Folders", systemImage: "folder", value: AppTab.folders) {
                        NavigationStack { FoldersView() }
                    }
                    .customizationID("folders")
                }
            }

            #if os(iOS)
            if !isCompact {
                Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                    NavigationStack { SettingsView() }
                }
                .customizationID("settings")
            }
            #endif

            Tab(value: AppTab.search, role: .search) {
                NavigationStack { GlobalSearchView() }
            }
        }
```

- [ ] **Step 2: Fall back to Library when the selected tab is not shown**

`@SceneStorage` already returns `.library` for a raw value that no longer decodes (`recent`, `favorites`, `bookmarks`, `catalogs`). A stored `folders` or `settings` on a compact iPhone width names a tab that is not shown. Add this helper inside `RootView`:

```swift
    /// Moves off a tab that the current width does not show.
    private func showVisibleTab() {
        if isCompact && (selection == .folders || selection == .settings) { selection = .library }
    }
```

and, directly after `.tabViewCustomization($customization)`, add:

```swift
        .onAppear(perform: showVisibleTab)
        .onChange(of: isCompact) { showVisibleTab() }
```

- [ ] **Step 3: Delete Recent and Favorites, retitle Notes**

In `Lukusali/Library/OtherTabs.swift` delete the `// MARK: - Recent` section with `struct RecentView` and the `// MARK: - Favorites & tags` section with `struct FavoritesView`. In `AnnotationsView`, change `.navigationTitle("Bookmarks")` to `.navigationTitle("Notes")` and its `// MARK:` line to `// MARK: - Notes: bookmarks, highlights and notes across the library`.

- [ ] **Step 4: Remove the Devices link from Settings**

In `Lukusali/Settings/SettingsView.swift`, in `Section("Library")`, delete:

```swift
                NavigationLink { DevicesView() } label: { Label("Devices", systemImage: "laptopcomputer.and.iphone") }
```

Keep the `Section("Linked Devices")`.

- [ ] **Step 5: Check nothing else uses the removed names**

Run: `grep -rn "RecentView\|FavoritesView\|AppTab\.\(recent\|favorites\|bookmarks\|catalogs\)" Lukusali`
Expected: no output.

- [ ] **Step 6: Build both apps**

Run the build command. Expected: `mac exit 0`, `ios exit 0`, no errors and no new warnings.

- [ ] **Step 7: Commit**

```bash
git add Lukusali/App/RootView.swift Lukusali/Library/OtherTabs.swift Lukusali/Settings/SettingsView.swift
git commit -m "Show Library, Notes, Devices and Search on every device"
```

---

### Task 3: Library with shelves and All Books

**Files:**
- Modify: `Lukusali/Library/LibraryViews.swift`
- Modify: `Lukusali/App/RootView.swift` (attach the importers)
- Modify: `Lukusali/Library/OtherTabs.swift` (`FoldersView` stops listening to `showFolderPicker`)

**Interfaces:**
- Consumes: `ShelfBook`, `LibraryShelf`, `LibraryShelf.Row` (Task 1); `AppTab` and the tab list (Task 2).
- Produces: `LibraryFilter` with `.shelf(LibraryShelf)` in place of `.favorites`, `.unread`, `.reading`, `.finished`; `LibraryShelf.title`; `struct LibraryImporters: ViewModifier`; `BookGridContent`, `BookListContent`, `ContinueReadingCell`. `BookGrid` is deleted; `BookList` stays (Search uses it).

- [ ] **Step 1: Filter by shelf and make `Book` a `ShelfBook`**

In `LibraryViews.swift`, replace `enum LibraryFilter` with:

```swift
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
```

In `filtered`, replace the four cases `.favorites`, `.unread`, `.reading` and `.finished` with:

```swift
        case .shelf(let shelf): list = list.filter { shelf.contains($0) }
```

and replace the search lines so they use the shared `query`:

```swift
        if !query.isEmpty {
            list = list.filter {
                $0.title.localizedCaseInsensitiveContains(query) || $0.author.localizedCaseInsensitiveContains(query)
                    || $0.tags.contains { $0.localizedCaseInsensitiveContains(query) } || ($0.series?.localizedCaseInsensitiveContains(query) ?? false)
            }
        }
```

- [ ] **Step 2: Move the pickers to one root-level modifier**

Several `LibraryView`s can be alive at once (the main page and pushed shelf grids), and each used to open its own picker. Add to `LibraryViews.swift`:

```swift
/// The Import Files and Add Folder pickers, attached once at the root so a request opens exactly one picker.
struct LibraryImporters: ViewModifier {
    @State private var library = LibraryStore.shared

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $library.showImporter, allowedContentTypes: BookFormat.importableTypes,
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { Task { _ = await library.importFiles(urls) } }
            }
            // A second file importer on the same view is ignored, so this one hangs off a background view.
            .background {
                Color.clear.fileImporter(isPresented: $library.showFolderPicker, allowedContentTypes: [.folder]) { result in
                    if case .success(let url) = result { Task { await library.addFolder(url) } }
                }
            }
    }
}
```

In `RootView.swift`, after `.modifier(TagPromptModifier())`, add `.modifier(LibraryImporters())`.

In `OtherTabs.swift`, in `FoldersView`, delete the line `.onChange(of: library.showFolderPicker) { _, v in if v { showPicker = true; library.showFolderPicker = false } }`. Its own Add Folder button and `fileImporter` stay: on iPhone it lives inside the Settings sheet, and a picker requested at the root could not appear over that sheet.

- [ ] **Step 3: Replace the `LibraryView` struct**

Replace the whole `struct LibraryView` with:

```swift
struct LibraryView: View {
    @Query private var books: [Book]
    @State private var library = LibraryStore.shared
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
    private var showsShelves: Bool { fixedFilter == nil && query.isEmpty }

    var body: some View {
        Group {
            if books.isEmpty {
                ContentUnavailableView {
                    Label("Your Library Is Empty", systemImage: "books.vertical")
                } description: {
                    Text("Import PDF, EPUB, FB2, MOBI, DjVu, TXT, RTF, DOCX, HTML or CBZ files, or add a folder.")
                } actions: {
                    Button("Import Books") { library.showImporter = true }.buttonStyle(.glassProminent)
                    Button("Add Folder") { library.showFolderPicker = true }.buttonStyle(.glass)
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
        .alert("Error", isPresented: Binding(get: { library.lastError != nil }, set: { if !$0 { library.lastError = nil } })) {
            Button("OK") { library.lastError = nil }
        } message: { Text(library.lastError ?? "") }
    }

    // MARK: Shelves

    @ViewBuilder
    private var shelves: some View {
        if let row = LibraryShelf.continueReading.row(from: books) {
            VStack(alignment: .leading, spacing: 10) {
                Text(LibraryShelf.continueReading.title).font(.title2.bold()).padding(.horizontal)
                ShelfScroller(books: row.books) { ContinueReadingCell(book: $0) }
            }
        }
        ForEach([LibraryShelf.favorites, .notStarted, .finished]) { shelf in
            if let row = shelf.row(from: books) {
                VStack(alignment: .leading, spacing: 10) {
                    NavigationLink {
                        LibraryView(title: shelf.title, fixedFilter: .shelf(shelf))
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(shelf.title).font(.title2.bold())
                            Text("\(row.total)").font(.title3).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal)
                    ShelfScroller(books: row.books) { BookGridCell(book: $0).frame(width: 110) }
                }
            }
        }
    }

    // MARK: All Books

    private func allBooks(_ items: [Book]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if fixedFilter == nil { Text("All Books").font(.title2.bold()) }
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
                    Button { library.showImporter = true } label: { Label("Import Files…", systemImage: "doc.badge.plus") }
                    Button { library.showFolderPicker = true } label: { Label("Add Folder…", systemImage: "folder.badge.plus") }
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
        // Body of the existing `filtered`, with the changes from Step 1.
    }
}
```

The last property is the existing `filtered` with its body kept as it is apart from the Step 1 changes; the comment above only marks where it goes. Rescan Library leaves the toolbar: it stays in pull to refresh and in the Mac command menu (⇧⌘R).

- [ ] **Step 4: Replace `BookGrid` with content views for the shared scroll view**

Delete `struct BookGrid`. Keep `struct BookList` (`GlobalSearchView` pushes it). Add:

```swift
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

/// A larger cover on the Continue Reading shelf, with its progress.
struct ContinueReadingCell: View {
    let book: Book
    var body: some View {
        Button { ReaderRouter.shared.open(book) } label: {
            VStack(alignment: .leading, spacing: 6) {
                BookCoverView(book: book).accessibilityHidden(true)
                ProgressView(value: book.progress)
                Text(Formatters.percent(book.progress)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Text(book.title).font(.footnote.weight(.semibold)).lineLimit(2)
            }
            .frame(width: 150)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { BookMenu(book: book) }
    }
}
```

`BookRow`'s swipe action only works inside a `List`; in `BookListContent` Favorite is still in the context menu.

- [ ] **Step 5: Check for leftovers**

Run: `grep -rn "BookGrid(\|\.unread\|\.reading\b\|LibraryFilter\.favorites\|LibraryFilter\.finished\|showImporter = false\|showFolderPicker = false" Lukusali`
Expected: no output.

- [ ] **Step 6: Run the tests and build both apps**

Run the test command (expected: 57 tests pass) and the build command (expected: `mac exit 0`, `ios exit 0`, no errors and no new warnings).

- [ ] **Step 7: Commit**

```bash
git add Lukusali/Library/LibraryViews.swift Lukusali/App/RootView.swift Lukusali/Library/OtherTabs.swift
git commit -m "Show shelves by reading state above All Books"
```

---

### Task 4: Remove OPDS catalogs from the app

**Files:**
- Delete: `Lukusali/OPDS/` (`OPDS.swift`, `OPDSViews.swift`, `OPDSCredentials.swift`)
- Modify: `Lukusali/Library/LibraryStore.swift`, `Lukusali/Models/Models.swift`, `Lukusali/Settings/SettingsView.swift`, `project.yml`, `Support/Info-iOS.plist`, `Support/Info-macOS.plist` (regenerated)

**Interfaces:**
- Consumes: Task 2 already removed the Catalogs tab.
- Produces: `SettingsBackup.catalogs: [Catalog]?`; `LibraryStore.removeCatalogsOnce()` (private).

- [ ] **Step 1: Delete the OPDS folder**

```bash
git rm -r Lukusali/OPDS
```

- [ ] **Step 2: Keep `OPDSCatalog` as an unused model**

In `Lukusali/Models/Models.swift`, replace the whole `OPDSCatalog` class with:

```swift
/// Unused since OPDS catalogs were removed. It stays in the SwiftData schema because dropping a model
/// forces a store migration, and if that failed `LukusaliApp` would fall back to an empty in-memory library.
/// `LibraryStore.removeCatalogsOnce()` deletes its rows.
@Model
final class OPDSCatalog {
    @Attribute(.unique) var uid: UUID
    var title: String
    var urlString: String
    var order: Int
    var username: String?

    init(title: String, urlString: String, order: Int) {
        self.uid = UUID()
        self.title = title
        self.urlString = urlString
        self.order = order
    }
}
```

- [ ] **Step 3: Replace catalog seeding with a one-time cleanup**

In `Lukusali/Library/LibraryStore.swift`, add `import Security` to the imports. In `attach(container:)` replace `seedCatalogsIfNeeded()` with `removeCatalogsOnce()`. Replace `seedCatalogsIfNeeded()` and `replaceRetiredCatalogs()` with:

```swift
    /// Catalogs were removed; on the first launch without them, delete their rows and saved logins.
    private func removeCatalogsOnce() {
        let key = "catalogs.removed"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        do {
            try context.delete(model: OPDSCatalog.self)
            try context.save()
        } catch {
            return // Try again on the next launch.
        }
        Self.deleteCatalogLogins()
        UserDefaults.standard.removeObject(forKey: "catalogs.seeded")
        UserDefaults.standard.set(true, forKey: key)
    }

    /// Deletes every login the catalogs kept in the Keychain (service `app.lukusali.reader.opds`).
    nonisolated private static func deleteCatalogLogins() {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "app.lukusali.reader.opds"]
        // The macOS file keychain can delete one match per call, so repeat until nothing is left.
        var attempts = 1000
        while attempts > 0, SecItemDelete(query as CFDictionary) == errSecSuccess { attempts -= 1 }
    }
```

Books once downloaded from catalogs are ordinary `Book` rows and stay.

- [ ] **Step 4: Settings without catalogs**

In `Lukusali/Settings/SettingsView.swift`:

Replace `struct SettingsBackup` with:

```swift
struct SettingsBackup: Codable {
    var version = 1
    var reader: ReaderSettings
    /// Written by versions that had OPDS catalogs. Old backups still import; their catalogs are ignored.
    var catalogs: [Catalog]? = nil
    struct Catalog: Codable { var title: String; var url: String }
}
```

Delete `@Query(sort: \OPDSCatalog.order) private var catalogs: [OPDSCatalog]`, the `NavigationLink { CatalogsView() } …` line, and, if nothing else uses it, `@Environment(\.modelContext) private var context`. In `makeBackup()` use `let b = SettingsBackup(reader: store.reader)`. In `restore(_:)` delete the three lines from `let existing = …` through the closing `}` of the `for` loop. Change the About text to:

```swift
                Text("Lukusali is a native reader for PDF, EPUB, FB2, MOBI, DjVu, TXT, RTF, DOCX, HTML and CBZ with read aloud, speed reading and hands-free scrolling. Its feature set is inspired by Librera Reader.")
```

- [ ] **Step 5: Remove the App Transport Security exception**

In `project.yml`, delete both blocks (one under the iOS app's `info.properties`, one under the macOS app's):

```yaml
        NSAppTransportSecurity:
          NSAllowsArbitraryLoads: true
```

Then run `xcodegen -q` and confirm: `grep -c NSAppTransportSecurity Support/Info-iOS.plist Support/Info-macOS.plist` prints `0` for both. Confirm `grep -n "network.client" Support/Lukusali-macOS.entitlements` still finds the key.

- [ ] **Step 6: Check what is left**

Run: `grep -rn "OPDS\|Catalog" Lukusali`
Expected: only the `OPDSCatalog` model in `Models.swift`, `OPDSCatalog.self` in the schema in `LukusaliApp.swift`, the cleanup in `LibraryStore.swift`, and `SettingsBackup.catalogs` / `Catalog` in `SettingsView.swift`.

Run: `grep -rn "http://" Lukusali`
Expected: no output.

- [ ] **Step 7: Run the tests and build both apps**

Run the test command (expected: 57 tests pass) and the build command (expected: `mac exit 0`, `ios exit 0`, no errors and no new warnings).

- [ ] **Step 8: Commit**

```bash
git add -A Lukusali project.yml Support/Info-iOS.plist Support/Info-macOS.plist
git commit -m "Remove OPDS catalogs and their network exception"
```

---

### Task 5: Docs without catalogs

**Files:**
- Modify: `README.md`, `docs/privacy.md`, `docs/appstore/listing.md`

Screenshot files are not deleted or retaken here. New screenshots are taken only when the person asks for the app to be run, with public-domain books only.

- [ ] **Step 1: README**

- Delete the line `  <img src="docs/screenshots/catalogs.jpg" width="200" alt="OPDS catalogs">`.
- Delete the line `  <img src="docs/screenshots/ipad/catalogs.jpg" width="420" alt="iPad Project Gutenberg catalog">`.
- Delete the `**Catalogs**` heading, its three bullets and the blank line after them.
- Delete the table row `| \`Lukusali/OPDS\` | OPDS catalog client |`.
- Search the README for any other "catalog" mention (`grep -n -i catalog README.md`) and reword or remove it. Where the README describes the library, add one bullet: `- Shelves for Continue Reading, Favorites, Not Started and Finished above the full library`.

- [ ] **Step 2: Privacy**

In `docs/privacy.md`, delete the two bullets that start with `- **Catalogs (OPDS).**` and `- **Catalog logins.**`. Then run `grep -n -i "catalog\|opds" docs/privacy.md`; expected: no output.

- [ ] **Step 3: App Store listing**

In `docs/appstore/listing.md`:

- Age rating row: replace the text after `4+` with `(no objectionable content; the app opens files the user chooses). Answer "No" to "Unrestricted web access": Wikipedia and web lookups open in the browser.`
- Promotional text: `One reader for every book you own: EPUB, PDF, DjVu, FB2, MOBI and comics, with shelves, themes, highlights and read-aloud.`
- English keywords: `ebook,epub,pdf,djvu,fb2,mobi,cbz,cbr,comics,reader,library,bookshelf,read aloud,highlight,notes`
- Russian keywords: `книги,читалка,epub,pdf,djvu,fb2,mobi,cbz,cbr,комиксы,библиотека,полка,чтение вслух,закладки`
- Replace the English `FREE BOOKS` heading and its three bullets with:

```
YOUR LIBRARY
• Shelves for Continue Reading, Favorites, Not Started and Finished
• Sort, filter by state, format or tag, and switch between grid and list
• Add folders, and see the libraries of your own nearby devices
```

- Replace the Russian `БЕСПЛАТНЫЕ КНИГИ` heading and its three bullets with:

```
ВАША БИБЛИОТЕКА
• Полки «Читаю сейчас», «Избранное», «Не начато» и «Прочитано»
• Сортировка, фильтр по состоянию, формату и тегу, сетка или список
• Добавление папок и библиотеки ваших устройств рядом
```

- Replace the `## Notes for App Review` paragraph with:

```
Lukusali is an ebook reader. It ships with no books. A public-domain EPUB (Pride and Prejudice from Project Gutenberg) is attached to these notes: save it to Files, then in Lukusali tap + → Import Files… and choose it. Background audio is used for the Read Aloud feature, which keeps reading the book with the screen locked.
```

- Screenshots, Mac line: `- Mac, 1440 × 900: \`docs/appstore/mac/\` (library, reading, appearance, night theme)`. Below the three screenshot lines add: `The catalog screenshots (\`iphone/6-catalogs.jpg\`, \`ipad/4-catalogs.jpg\`, \`mac/5-catalogs.jpg\`) show a removed feature and must be replaced with library-shelf screenshots before the next submission.`
- Check the subtitle and both descriptions once more: `grep -n -i "catalog\|opds\|gutenberg\|каталог" docs/appstore/listing.md`. Expected: only the App Review note's attached book and the screenshot reminder.

- [ ] **Step 4: Commit**

```bash
git add README.md docs/privacy.md docs/appstore/listing.md
git commit -m "Describe the library without catalogs"
```
