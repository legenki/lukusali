# Reading Room Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give Lukusali the approved "Reading Room" look, show each linked device's first five books (remembered while it is away), and record minutes and pages read per day on a Today card.

**Architecture:**

- **Part 1 (Tasks 1–5): the look.** It adds a small design layer, `Lukusali/Support/ReadingRoom.swift`, made of colours, background, glass card, icon tile and shelf ledge. Existing views are restyled with it, and the macOS root moves to a `NavigationSplitView`.
- **Part 2 (Tasks 6–7): device previews.** They reuse the existing Radar `list` and `coverRequest` messages and store each preview on disk.
- **Part 3 (Tasks 8–10): reading tracking.** It adds a SwiftData `ReadingDay` model, a tracker attached to the reader, and the Today card.
- Pure logic lives in `nonisolated` files that are also compiled into the RadarKitTests bundle.

**Tech Stack:** Swift 6, SwiftUI (iOS, iPadOS and macOS 26), SwiftData, Network (the existing RadarKit), Swift Testing, XcodeGen.

**Spec:** `docs/superpowers/specs/2026-12-21-reading-room-design.md`. Read the section your task names.

**Mockups:** Figma file "Lukusali — Sidebar & Devices", page "v2 — Reading Room". These are for orientation only; the spec and this plan are binding.

## Global Constraints

- Platforms: iOS, iPadOS and macOS 26, SwiftUI, Swift 6. The app module defaults to MainActor isolation.
- Apple structure stays native: navigation, tab bar, toolbars, sheets, lists, Liquid Glass.
- No new dependencies. The Radar protocol does not change.
- The reader screens (EPUB, PDF, DjVu, comics) keep their own reading themes. This work does not restyle them.
- Light and dark: the app follows the system appearance. Each Reading Room colour has a dark and a light value.
- Fonts: SF Pro for interface text. New York for quotes in Notes.
- Reading data stays on the device: no sync and no sharing.
- Tests: pure logic goes into files compiled into the non-hosted RadarKitTests bundle (marked `nonisolated`). No hosted app tests. Never launch the app (Mac, simulator or device) while implementing.
- The team ID is passed only on the command line as `DEVELOPMENT_TEAM="$T"`, with T read from `/private/tmp/claude-501/s/502102471339/scratchpad/team`. Never write it into a file.
- Every commit ends with the trailer `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Only public-domain book titles appear in code, tests and docs.

## Commands

Tests (65 tests pass before this plan; each task says the new count):

```bash
cd /Users/andy/Documents/GitHub/lukusali && T=$(cat /private/tmp/claude-501/s/502102471339/scratchpad/team) && xcodegen -q && xcodebuild test -project Lukusali.xcodeproj -scheme Lukusali-macOS -destination 'platform=macOS' -only-testing:RadarKitTests DEVELOPMENT_TEAM="$T" -allowProvisioningUpdates 2>&1 | grep -E "Test run with|TEST SUCCEEDED|TEST FAILED|error:" | tail -5
```

Builds (both must succeed with no new warnings in `Lukusali/`):

```bash
cd /Users/andy/Documents/GitHub/lukusali && T=$(cat /private/tmp/claude-501/s/502102471339/scratchpad/team) && xcodegen -q && xcodebuild build -project Lukusali.xcodeproj -scheme Lukusali-macOS -destination 'platform=macOS' DEVELOPMENT_TEAM="$T" -allowProvisioningUpdates 2>&1 | grep -E "warning:.*Lukusali/|error:|BUILD (SUCCEEDED|FAILED)" | tail -20
```

```bash
cd /Users/andy/Documents/GitHub/lukusali && xcodebuild build -project Lukusali.xcodeproj -scheme Lukusali-iOS -destination 'generic/platform=iOS Simulator' 2>&1 | grep -E "warning:.*Lukusali/|error:|BUILD (SUCCEEDED|FAILED)" | tail -20
```

`xcodegen` changes `Lukusali.xcodeproj/project.pbxproj` when files are added: commit it with the task.

To add a file to the test bundle, list it under `RadarKitTests.sources` in `project.yml`. XcodeGen refuses a listed file that does not exist yet, so create the file before running xcodegen.

## File map

| File | Task | Role |
|---|---|---|
| `Lukusali/Support/ReadingRoom.swift` (new) | 1 | Palette, background, glass card, icon tile, shelf ledge |
| `Lukusali/Library/BookCovers.swift` (new) | 2 | Hardback finish, `OpenBookCover`; `BookCoverView` and `GeneratedCover` move here |
| `Lukusali/App/RootView.swift` | 1, 3, 10 | Tint and background; macOS split view; Today card slot |
| `Lukusali/App/MacSidebar.swift` (new) | 3 | macOS sidebar rows and counts |
| `Lukusali/Library/LibraryViews.swift` | 2, 4, 10 | Shelves, Continue Reading and Now Reading cards, headers |
| `Lukusali/Models/Models.swift` | 4, 8 | `Book.positionNote`, `readSeconds`, `readProgress`; `ReadingDay` |
| `Lukusali/Library/LibraryStore.swift` | 4, 8 | Saves `positionNote`; reading activity helpers |
| `Lukusali/Library/OtherTabs.swift` | 1, 5 | Background; Notes highlights redesign |
| `Lukusali/Radar/DevicePreview.swift` (new, test bundle) | 6 | Preview model, first-five choice, refresh rule |
| `Lukusali/Radar/DevicePreviewStore.swift` (new) | 6 | Files under Application Support |
| `Lukusali/Radar/LibraryRadarProvider.swift` | 6 | Lists books in Library order |
| `Lukusali/Radar/PeerService.swift` | 7 | Fetches previews; deletes them on unlink |
| `Lukusali/Radar/RadarViews.swift` | 7 | Device cards, link hint |
| `Lukusali/Reader/ReadingMath.swift` (new, test bundle) | 8 | Day splitting, idle cut-off, page steps, time left |
| `Lukusali/Reader/ReadingTracker.swift` (new) | 9 | Counts time and pages while reading |
| `Lukusali/Reader/ReaderView.swift` | 9 | Attaches the tracker |
| `Lukusali/Settings/SettingsView.swift` | 1, 9 | Background, icon tiles; Clear Reading Activity |
| `Lukusali/Library/TodayCard.swift` (new) | 10 | Today card |
| `docs/privacy.md`, `docs/appstore/listing.md` | 9 | One privacy line |

---

## Part 1. Reading Room style

### Task 1: Reading Room design layer and app-wide palette

Spec: "Part 1 → Palette", "Icon tiles", "Covers" (ledge only).

**Files:**
- Create: `Lukusali/Support/ReadingRoom.swift`
- Modify: `Lukusali/App/RootView.swift` (tint)
- Modify: the root views of Library (`LibraryViews.swift`, `LibraryView.body`), Notes, Search and Folders (`OtherTabs.swift`), Devices (`RadarViews.swift`, `DevicesView.body`) and Settings (`SettingsView.swift`): add the background.

**Interfaces:**
- Produces:
  - `enum ReadingRoom` with static `Color`s: `backgroundTop`, `backgroundBottom`, `glow`, `text`, `secondaryText`, `accent`, `accentDeep`, `positive`, `tileTop`, `tileBottom`, `glassFill`, `glassStroke`.
  - `View.readingRoomBackground()`.
  - `View.readingRoomCard(radius: CGFloat = 24)`.
  - `struct IconTile: View { init(_ systemImage: String, selected: Bool, size: CGFloat = 26) }`.
  - `struct ShelfLedge: View`.

- [ ] **Step 1: Create `Lukusali/Support/ReadingRoom.swift`**

```swift
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The app's "Reading Room" look: warm ink in dark mode, warm paper in light mode, amber accent.
/// The reader screens keep their own themes and do not use this.
enum ReadingRoom {
    static let backgroundTop = Color(light: 0xF7F1E7, dark: 0x221B16)
    static let backgroundBottom = Color(light: 0xEFE6D8, dark: 0x120E0B)
    static let glow = Color(light: 0xE8A85C, dark: 0xE8A85C, lightOpacity: 0.14, darkOpacity: 0.16)
    static let text = Color(light: 0x2A211B, dark: 0xF3EBDD)
    static let secondaryText = Color(light: 0x2A211B, dark: 0xF3EBDD, lightOpacity: 0.6, darkOpacity: 0.55)
    static let accent = Color(light: 0xB8732E, dark: 0xE8A85C)
    static let accentDeep = Color(light: 0xA9522E, dark: 0xC8643C)
    static let positive = Color(light: 0x5E7F4C, dark: 0xA8D08D)
    static let tileTop = Color(light: 0xB3A493, dark: 0xA0907F)
    static let tileBottom = Color(light: 0x7A6B5E, dark: 0x5E5047)
    static let glassFill = Color(light: 0xFFFFFF, dark: 0xFFF4E6, lightOpacity: 0.55, darkOpacity: 0.07)
    static let glassStroke = Color(light: 0x2A211B, dark: 0xFFF4E6, lightOpacity: 0.08, darkOpacity: 0.12)

    /// Amber to terracotta: the selected tile, progress bars and the Resume button.
    static var accentGradient: LinearGradient {
        LinearGradient(colors: [Color(light: 0xD89A55, dark: 0xF2BE78), accentDeep], startPoint: .top, endPoint: .bottom)
    }
}

extension Color {
    /// A colour that follows the system appearance. Hex values are 0xRRGGBB.
    init(light: UInt32, dark: UInt32, lightOpacity: Double = 1, darkOpacity: Double = 1) {
        func components(_ hex: UInt32) -> (CGFloat, CGFloat, CGFloat) {
            (CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255)
        }
        let l = components(light), d = components(dark)
        #if os(iOS)
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: d.0, green: d.1, blue: d.2, alpha: darkOpacity)
                : UIColor(red: l.0, green: l.1, blue: l.2, alpha: lightOpacity)
        })
        #else
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: d.0, green: d.1, blue: d.2, alpha: darkOpacity)
                : NSColor(srgbRed: l.0, green: l.1, blue: l.2, alpha: lightOpacity)
        })
        #endif
    }
}

/// The Reading Room background: a vertical gradient with a soft glow in the top-right corner.
struct ReadingRoomBackground: View {
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(colors: [ReadingRoom.backgroundTop, ReadingRoom.backgroundBottom], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [ReadingRoom.glow, .clear], center: UnitPoint(x: 0.85, y: 0.05),
                               startRadius: 0, endRadius: max(proxy.size.width, proxy.size.height) * 0.6)
            }
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// Puts the Reading Room background behind a whole screen, including lists and forms.
    func readingRoomBackground() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background { ReadingRoomBackground() }
    }

    /// A glass card: a warm translucent fill, a hairline stroke and continuous corners.
    func readingRoomCard(radius: CGFloat = 24) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .background(ReadingRoom.glassFill, in: shape)
            .overlay(shape.strokeBorder(ReadingRoom.glassStroke, lineWidth: 1))
    }
}

/// An SF Symbol on a small rounded square with a warm gradient: amber when selected, stone otherwise.
struct IconTile: View {
    let systemImage: String
    let selected: Bool
    var size: CGFloat = 26

    init(_ systemImage: String, selected: Bool, size: CGFloat = 26) {
        self.systemImage = systemImage
        self.selected = selected
        self.size = size
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.31, style: .continuous)
        Image(systemName: systemImage)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(Color(light: 0xFFF8EE, dark: 0xFFF8EE))
            .frame(width: size, height: size)
            .background {
                shape.fill(selected
                           ? ReadingRoom.accentGradient
                           : LinearGradient(colors: [ReadingRoom.tileTop, ReadingRoom.tileBottom], startPoint: .top, endPoint: .bottom))
            }
            .overlay(shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.75))
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            .accessibilityHidden(true)
    }
}

/// A thin amber line under a shelf of books that fades out at both ends.
struct ShelfLedge: View {
    var body: some View {
        LinearGradient(stops: [.init(color: ReadingRoom.accent.opacity(0), location: 0),
                               .init(color: ReadingRoom.accent.opacity(0.28), location: 0.5),
                               .init(color: ReadingRoom.accent.opacity(0), location: 1)],
                       startPoint: .leading, endPoint: .trailing)
            .frame(height: 3)
            .clipShape(Capsule())
            .accessibilityHidden(true)
    }
}
```

- [ ] **Step 2: Apply the tint and backgrounds**

In `RootView.body`, add `.tint(ReadingRoom.accent)` right after the `TabView { … }` closing modifiers (after `.tabViewCustomization($customization)`).

Add `.readingRoomBackground()` as the last modifier of each screen's root view, after `.navigationTitle(...)`:
- `LibraryView` (`LibraryViews.swift`);
- `AnnotationsView`, `GlobalSearchView` and `FoldersView` (`OtherTabs.swift`);
- `DevicesView` (`RadarViews.swift`);
- `SettingsView` (`SettingsView.swift`).

Do not add it to `ReaderView` or to sheets.

In `SettingsView`, give each section's first-level navigation or toggle row an `IconTile` in its `Label` icon where the row already has an SF Symbol (`Label { Text(…) } icon: { IconTile("…", selected: false, size: 24) }`). Rows without a symbol stay as they are.

- [ ] **Step 3: Build both platforms**

Run the two build commands. Expected: `BUILD SUCCEEDED` twice, no `warning:` lines in `Lukusali/`.

- [ ] **Step 4: Commit**

```bash
git add Lukusali/Support/ReadingRoom.swift Lukusali/App/RootView.swift Lukusali/Library/LibraryViews.swift Lukusali/Library/OtherTabs.swift Lukusali/Radar/RadarViews.swift Lukusali/Settings/SettingsView.swift Lukusali.xcodeproj/project.pbxproj
git commit -m "Add the Reading Room palette and backgrounds" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 2: Hardback covers, open books and shelf ledges

Spec: "Part 1 → Covers", "Books in progress".

**Files:**
- Create: `Lukusali/Library/BookCovers.swift`. Move `BookCoverView` and `GeneratedCover` here unchanged from `LibraryViews.swift:497-544`, then add the code below.
- Modify: `Lukusali/Library/LibraryViews.swift`. Remove the moved structs. Add a `ShelfLedge` under each `ShelfScroller` in `shelves`.
- Modify: `Lukusali/Radar/RadarViews.swift` (`RemoteBookCell`). Replace its hand-made clip and shadow with `.hardbackFinish()`.

**Interfaces:**
- Consumes: `ReadingRoom`, `ShelfLedge` (Task 1).
- Produces:
  - `View.hardbackFinish()`.
  - `struct OpenBookCover<Cover: View>: View { init(@ViewBuilder cover: () -> Cover) }`, which draws pages and a ribbon behind and beside any cover.
  - `struct BookCoverView` with a new `var open: Bool = false`, which shows `OpenBookCover` when true.

- [ ] **Step 1: Add the hardback finish and the open book to `BookCovers.swift`**

```swift
/// Makes a flat cover look like a hardback: a shaded spine, a soft sheen, a two-layer shadow,
/// tight corners at the spine and rounder ones at the outer edge.
struct HardbackFinish: ViewModifier {
    func body(content: Content) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2,
                                           bottomTrailingRadius: 5, topTrailingRadius: 5, style: .continuous)
        content
            .overlay(alignment: .leading) {
                LinearGradient(stops: [.init(color: .black.opacity(0.45), location: 0),
                                       .init(color: .black.opacity(0.1), location: 0.6),
                                       .init(color: .white.opacity(0.18), location: 0.75),
                                       .init(color: .white.opacity(0), location: 1)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 8)
            }
            .overlay {
                LinearGradient(colors: [.white.opacity(0.12), .clear, .black.opacity(0.18)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .clipShape(shape)
            .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
            .shadow(color: .black.opacity(0.35), radius: 8, y: 5)
    }
}

extension View {
    func hardbackFinish() -> some View { modifier(HardbackFinish()) }
}

/// A book being read: the cover sits ajar over a cream page block, with a ribbon at the reader's place.
struct OpenBookCover<Cover: View>: View {
    @ViewBuilder let cover: () -> Cover

    var body: some View {
        // Proportions from the mockup: pages are 108% of the cover's width, offset 24% to the right.
        cover()
            .padding(.trailing, 0)
            .background(alignment: .leading) {
                GeometryReader { proxy in
                    let w = proxy.size.width, h = proxy.size.height
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(LinearGradient(stops: [.init(color: Color(light: 0xE4D8C2, dark: 0xE9DFCC), location: 0),
                                                         .init(color: Color(light: 0xF3EADB, dark: 0xF6EEDF), location: 0.85),
                                                         .init(color: Color(light: 0xD2C4AB, dark: 0xD8CBB4), location: 1)],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: w * 1.08, height: h * 0.97)
                            .offset(x: w * 0.24, y: h * 0.03)
                            .shadow(color: .black.opacity(0.35), radius: 6, y: 4)
                        // Fine page edges on the right.
                        ForEach(0..<4, id: \.self) { i in
                            Rectangle().fill(Color(light: 0xBFAE93, dark: 0xBFAE93).opacity(0.4))
                                .frame(width: 1, height: h * 0.92)
                                .offset(x: w * 1.22 + CGFloat(i) * 1.6, y: h * 0.055)
                        }
                        // Ribbon hanging below the pages.
                        RibbonShape().fill(ReadingRoom.accentDeep)
                            .frame(width: max(6, w * 0.08), height: h * 0.16)
                            .offset(x: w * 1.0, y: h * 0.98)
                    }
                }
            }
            .overlay(alignment: .trailing) {
                // The shadow where the cover meets the pages.
                LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 10)
                    .offset(x: 10)
                    .allowsHitTesting(false)
            }
            .padding(.trailing, 30)
            .padding(.bottom, 14)
    }
}

/// A bookmark ribbon with a notched end.
struct RibbonShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - rect.width * 0.5))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
```

- [ ] **Step 2: Use the finish in `BookCoverView` and add `open`**

Replace the body of the moved `BookCoverView` with the code below. Keep `GeneratedCover` unchanged.

```swift
struct BookCoverView: View {
    let book: Book
    /// Draws the book ajar with its pages and ribbon (a book in progress).
    var open: Bool = false

    var body: some View {
        if open {
            OpenBookCover { face }
        } else {
            face
        }
    }

    private var face: some View {
        Color.clear
            .aspectRatio(0.68, contentMode: .fit)
            .overlay {
                if let img = CoverCache.shared.image(for: book.uid.uuidString, data: book.coverData) {
                    Image(decorative: img, scale: 1).resizable().scaledToFill()
                } else {
                    GeneratedCover(title: book.title, author: book.author, format: book.format)
                }
            }
            .hardbackFinish()
    }
}
```

- [ ] **Step 3: Use the finish in `RemoteBookCell` and add shelf ledges**

- In `RemoteBookCell` (`RadarViews.swift`), replace the two modifiers `.clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))` and `.shadow(color: .black.opacity(0.18), radius: 6, y: 3)` with `.hardbackFinish()`.
- In `LibraryView.shelves`, inside each shelf's `VStack`, add `ShelfLedge().padding(.horizontal)` right after the `ShelfScroller(...)` line. This covers both the Continue Reading block and the `ForEach` block.

- [ ] **Step 4: Build both platforms**

Run both build commands. Expected: `BUILD SUCCEEDED` twice, no new warnings.

- [ ] **Step 5: Commit**

```bash
git add Lukusali/Library/BookCovers.swift Lukusali/Library/LibraryViews.swift Lukusali/Radar/RadarViews.swift Lukusali.xcodeproj/project.pbxproj
git commit -m "Draw covers as hardbacks and books in progress ajar" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 3: macOS sidebar without a collapse button

Spec: "Part 1 → Mac sidebar".

**Files:**
- Create: `Lukusali/App/MacSidebar.swift`
- Modify: `Lukusali/App/RootView.swift`

**Interfaces:**
- Consumes: `IconTile` (Task 1); `AppTab` (RootView.swift).
- Produces:
  - `struct MacSidebar: View { @Binding var selection: AppTab; var footer: AnyView? }`. Task 10 passes the Today card as `footer`.
  - `RootView` on macOS renders `NavigationSplitView { MacSidebar } detail: { destination(selection) }`.

- [ ] **Step 1: Create `Lukusali/App/MacSidebar.swift`**

```swift
#if os(macOS)
import SwiftUI
import SwiftData

/// The Mac sidebar: icon tiles, labels and counts. It is always shown; the split view's toggle is removed.
struct MacSidebar: View {
    @Binding var selection: AppTab
    /// Shown pinned to the bottom of the sidebar (the Today card).
    var footer: AnyView?
    @Query private var books: [Book]
    @Query private var highlights: [HighlightItem]
    @State private var radar = PeerService.shared

    var body: some View {
        List(selection: Binding(get: { Optional(selection) }, set: { if let s = $0 { selection = s } })) {
            row(.library, "Library", "books.vertical", count: books.count)
            row(.notes, "Notes", "note.text", count: highlights.count)
            row(.devices, "Devices", "laptopcomputer.and.iphone", count: radar.linked.count)
            row(.search, "Search", "magnifyingglass", count: nil)
            Section("Sources") {
                row(.folders, "Folders", "folder", count: nil)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            if let footer { footer.padding(.horizontal, 10).padding(.bottom, 10) }
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 232, max: 280)
        .toolbar(removing: .sidebarToggle)
    }

    private func row(_ tab: AppTab, _ title: LocalizedStringKey, _ symbol: String, count: Int?) -> some View {
        HStack(spacing: 10) {
            IconTile(symbol, selected: selection == tab)
            Text(title)
                .font(.body.weight(selection == tab ? .semibold : .medium))
            Spacer(minLength: 4)
            if let count, count > 0 {
                Text("\(count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
        .tag(tab)
    }
}
#endif
```

- [ ] **Step 2: Split `RootView.body` by platform**

In `RootView`:

1. Move the existing `TabView(selection: $selection) { … }` with its `.tabViewStyle`, `.tabViewCustomization`, `.onAppear(perform: showVisibleTab)` and `.onChange(of: isCompact)` into `private var tabs: some View`. Keep the body unchanged.
2. Add this property:

```swift
    #if os(macOS)
    private var split: some View {
        NavigationSplitView {
            MacSidebar(selection: $selection, footer: nil)
        } detail: {
            NavigationStack {
                switch selection {
                case .library, .settings: LibraryView()
                case .notes: AnnotationsView()
                case .devices: DevicesView()
                case .folders: FoldersView()
                case .search: GlobalSearchView()
                }
            }
            // A new stack per destination, so navigation inside one tab does not leak into another.
            .id(selection)
        }
    }
    #endif
```

3. In `body`, replace the `TabView(…) { … }` expression with a platform switch. Keep every modifier that followed it (from `.task {` to the end) unchanged:

```swift
        Group {
            #if os(macOS)
            split
            #else
            tabs
            #endif
        }
        .tint(ReadingRoom.accent)
```

4. Remove the `.tint` that Task 1 added after the TabView; the `Group` now carries it.

macOS has no Settings tab (it uses the Settings window), so the `.settings` case falls back to Library.

- [ ] **Step 3: Build both platforms**

Run both build commands. Expected: `BUILD SUCCEEDED` twice, no new warnings.

- [ ] **Step 4: Commit**

```bash
git add Lukusali/App/MacSidebar.swift Lukusali/App/RootView.swift Lukusali.xcodeproj/project.pbxproj
git commit -m "Use a fixed sidebar with icon tiles on the Mac" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 4: Continue Reading and Now Reading cards

Spec: "Part 1 → Library".

**Files:**
- Modify: `Lukusali/Models/Models.swift`. Add `var positionNote: String?` to `Book`, after `pageCleanupStrength`; optional, so no migration code is needed.
- Modify: `Lukusali/Reader/ReaderEngine.swift:97` (`saveProgress`). Pass the position label.
- Modify: `Lukusali/Library/LibraryStore.swift:289` (`saveProgress`). Store it.
- Modify: `Lukusali/Library/LibraryViews.swift`. Replace `ContinueReadingCell`; add `NowReadingCard`; add the header row with a count and "See All".

**Interfaces:**
- Consumes: `BookCoverView(book:open:)` (Task 2); `readingRoomCard`, `ReadingRoom.accent`, `ReadingRoom.accentGradient` (Task 1).
- Produces:
  - `Book.positionNote: String?`.
  - `LibraryStore.saveProgress(_ book: Book, locator: Locator, progress: Double, positionNote: String?)`.
  - `struct ReadingProgressBar: View { let progress: Double }`.
  - `struct ContinueReadingCard: View { let book: Book; var timeLeft: String? = nil }`.
  - `struct NowReadingCard: View { let book: Book; var timeLeft: String? = nil }`.
  - Task 10 fills `timeLeft`.

- [ ] **Step 1: Store the position label with the progress**

In `LibraryStore.saveProgress`, change the signature to `func saveProgress(_ book: Book, locator: Locator, progress: Double, positionNote: String? = nil)` and add `if let positionNote { book.positionNote = positionNote }` after `book.locatorJSON = locator.json`.

In `ReaderSession.saveProgress()`, call `LibraryStore.shared.saveProgress(book, locator: engine.locator, progress: engine.progress, positionNote: engine.positionLabel)`.

- [ ] **Step 2: Add the cards to `LibraryViews.swift`, replacing `ContinueReadingCell`**

```swift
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
```

- [ ] **Step 3: Use the cards in `shelves`**

Replace the Continue Reading block at the top of `LibraryView.shelves` with:

```swift
        if let row = LibraryShelf.continueReading.row(from: books) {
            if sizeClass == .compact, let first = row.books.first {
                NowReadingCard(book: first).padding(.horizontal)
                if row.books.count > 1 {
                    shelfHeader(LibraryShelf.continueReading, total: row.total - 1)
                    ShelfScroller(books: Array(row.books.dropFirst())) { BookGridCell(book: $0, open: true).frame(width: 110) }
                    ShelfLedge().padding(.horizontal)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    shelfHeader(LibraryShelf.continueReading, total: row.total)
                    ShelfScroller(books: row.books) { ContinueReadingCard(book: $0) }
                }
            }
        }
```

Replace the header inside the `ForEach` shelves block with `shelfHeader(shelf, total: row.total)` and add:

```swift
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
```

Give `BookGridCell` a new `var open: Bool = false` property and pass it to its `BookCoverView(book: book, open: open)`.

- [ ] **Step 4: Build both platforms**

Run both build commands. Expected: `BUILD SUCCEEDED` twice, no new warnings.

- [ ] **Step 5: Commit**

```bash
git add Lukusali/Models/Models.swift Lukusali/Reader/ReaderEngine.swift Lukusali/Library/LibraryStore.swift Lukusali/Library/LibraryViews.swift
git commit -m "Show books in progress as Continue Reading and Now Reading cards" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 5: Notes highlights as quote cards

Spec: "Part 1 → Notes".

**Files:**
- Modify: `Lukusali/Library/OtherTabs.swift`. Change the highlights mode of `AnnotationsView` (`mode == 1`); bookmarks stay a list.

**Interfaces:**
- Consumes: `readingRoomCard`, `BookCoverView` (Tasks 1–2); `HighlightItem` fields `text`, `note`, `color` and `locator`, plus the existing grouping helper for highlights next to `groupedBookmarks`.
- Produces: `struct HighlightCard: View { let item: HighlightItem }`.

- [ ] **Step 1: Read the current highlights branch**

Read `OtherTabs.swift:38-70` and note:
- the name of the highlights grouping helper (the counterpart of `groupedBookmarks`);
- how a highlight opens: `ReaderRouter.shared.open(book, at:)`;
- how the edit sheet is triggered (`editing = h`).

Keep those behaviours.

- [ ] **Step 2: Replace the highlights `List` with a scrolling column of groups**

Use this structure, keeping the existing swipe and context actions as `.contextMenu` items (Edit Note, Delete):

```swift
ScrollView {
    VStack(alignment: .leading, spacing: 24) {
        Text("\(highlights.count) highlights in \(groupedHighlights.count) books")
            .font(.title2.bold())
        ForEach(groupedHighlights, id: \.0.uid) { book, items in
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    BookCoverView(book: book).frame(width: 68)
                    Text(book.title).font(.footnote.weight(.semibold)).lineLimit(3)
                    Text(book.displayAuthor).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                .frame(width: 84, alignment: .leading)
                VStack(spacing: 12) {
                    ForEach(items) { h in
                        Button { ReaderRouter.shared.open(book, at: h.locator) } label: { HighlightCard(item: h) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Edit Note", systemImage: "square.and.pencil") { editing = h }
                                Button("Delete", systemImage: "trash", role: .destructive) { context.delete(h) }
                            }
                    }
                }
            }
        }
    }
    .padding()
}
```

On compact width (iPhone), the book column goes above the cards: wrap the `HStack` in `ViewThatFits(in: .horizontal)` with a `VStack` alternative. If a group helper with that name does not exist, use the existing one and keep its tuple shape.

- [ ] **Step 3: Add `HighlightCard`**

```swift
/// One highlight: a bar in its colour, the quote in New York italic, an optional note and its place.
struct HighlightCard: View {
    let item: HighlightItem

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            RoundedRectangle(cornerRadius: 2).fill(item.color.swatch).frame(width: 4)
            VStack(alignment: .leading, spacing: 8) {
                Text("“\(item.text)”")
                    .font(.system(.title3, design: .serif).italic())
                    .lineSpacing(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !item.note.isEmpty {
                    Text(item.note).font(.callout)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(item.color.swatch.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                Text(item.locationText).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .readingRoomCard(radius: 18)
    }
}
```

`item.color.swatch` is the existing accessor (`ReaderSheets.swift:48`). `item.locationText` stands for the location line the current highlights row already shows under the text: reuse that expression inline; do not add a new property. The existing `@Query` sort (newest first) stays.

- [ ] **Step 4: Build both platforms**

Run both build commands. Expected: `BUILD SUCCEEDED` twice, no new warnings.

- [ ] **Step 5: Commit**

```bash
git add Lukusali/Library/OtherTabs.swift
git commit -m "Show highlights as quote cards grouped by book" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

## Part 2. Device previews

### Task 6: Preview model, storage and server order

Spec: "Part 2 → Fetching" (server order), "Storage".

**Files:**
- Create: `Lukusali/Radar/DevicePreview.swift` (pure, `nonisolated`, compiled into RadarKitTests)
- Create: `Lukusali/Radar/DevicePreviewStore.swift`
- Create: `Tests/RadarKitTests/DevicePreviewTests.swift`
- Modify: `project.yml`: add `- path: Lukusali/Radar/DevicePreview.swift` under `RadarKitTests.sources`.
- Modify: `Lukusali/Radar/LibraryRadarProvider.swift` (`radarBooks()`): Library order.

**Interfaces:**
- Consumes: `RemoteBook` (RadarKit); `LibraryShelf.openedFirst` (LibraryShelf.swift; check its exact signature, it sorts `ShelfBook`s).
- Produces:
  - `struct DevicePreview: Codable, Equatable, Sendable { var deviceID: String; var totalBooks: Int; var entries: [Entry]; var fetchedAt: Date }`.
  - `struct DevicePreview.Entry: Codable, Equatable, Sendable { var id: String; var title: String; var author: String; var format: String; var progress: Double; var coverFile: String? }`.
  - `static func DevicePreview.make(deviceID:books:fetchedAt:) -> DevicePreview`.
  - `static func DevicePreview.shouldRefresh(last: Date?, now: Date, screenReopened: Bool) -> Bool`.
  - `var DevicePreview.Entry.isInProgress: Bool`.
  - `@MainActor final class DevicePreviewStore` with `static let shared`, `func preview(for deviceID: String) -> DevicePreview?`, `func coverURL(deviceID: String, entry: DevicePreview.Entry) -> URL?`, `func save(_ preview: DevicePreview, covers: [String: Data])` (key = entry id) and `func remove(deviceID: String)`.

- [ ] **Step 1: Write the failing tests**

`Tests/RadarKitTests/DevicePreviewTests.swift`:

```swift
import Foundation
import Testing
import RadarKit

private func book(_ id: String, progress: Double = 0) -> RemoteBook {
    RemoteBook(id: id, title: "Title \(id)", author: "Author", format: "epub", fileName: "\(id).epub",
               fileSize: 1, progress: progress, locatorJSON: nil, contentHash: nil)
}

@Suite struct DevicePreviewTests {
    @Test func keepsFirstFiveInOrderAndTheTotal() {
        let books = (1...8).map { book("\($0)") }
        let preview = DevicePreview.make(deviceID: "d", books: books, fetchedAt: Date(timeIntervalSince1970: 0))
        #expect(preview.totalBooks == 8)
        #expect(preview.entries.map(\.id) == ["1", "2", "3", "4", "5"])
        #expect(preview.entries.allSatisfy { $0.coverFile == nil })
    }

    @Test func fewerThanFiveKeepsAll() {
        let preview = DevicePreview.make(deviceID: "d", books: [book("a"), book("b")], fetchedAt: .now)
        #expect(preview.entries.count == 2 && preview.totalBooks == 2)
    }

    @Test func inProgressIsBetweenZeroAndOne() {
        let p = DevicePreview.make(deviceID: "d", books: [book("a", progress: 0.4), book("b", progress: 0), book("c", progress: 1)], fetchedAt: .now)
        #expect(p.entries.map(\.isInProgress) == [true, false, false])
    }

    @Test func roundTripsThroughJSON() throws {
        let p = DevicePreview.make(deviceID: "d", books: [book("a", progress: 0.5)], fetchedAt: Date(timeIntervalSince1970: 1000))
        let data = try JSONEncoder().encode(p)
        #expect(try JSONDecoder().decode(DevicePreview.self, from: data) == p)
    }

    @Test func refreshesAfterTenMinutesOrWhenTheScreenReopens() {
        let t = Date(timeIntervalSince1970: 10_000)
        #expect(DevicePreview.shouldRefresh(last: nil, now: t, screenReopened: false))
        #expect(!DevicePreview.shouldRefresh(last: t.addingTimeInterval(-599), now: t, screenReopened: false))
        #expect(DevicePreview.shouldRefresh(last: t.addingTimeInterval(-600), now: t, screenReopened: false))
        #expect(DevicePreview.shouldRefresh(last: t.addingTimeInterval(-5), now: t, screenReopened: true))
    }
}
```

- [ ] **Step 2: Create the model file (stub), add it to `project.yml`, and run the tests**

First create `Lukusali/Radar/DevicePreview.swift` containing only `import Foundation`. Add it to `project.yml` under `RadarKitTests.sources`, after `PageCleanupMath.swift`:

```yaml
      - path: Lukusali/Radar/DevicePreview.swift
```

Run the test command. Expected: FAIL, with compile errors such as "cannot find 'DevicePreview' in scope".

- [ ] **Step 3: Write `DevicePreview.swift`**

```swift
import Foundation
import RadarKit

/// What the Devices screen shows for a linked device: its first five books and how many it has,
/// remembered so they can be shown while the device is away.
nonisolated struct DevicePreview: Codable, Equatable, Sendable {
    static let maxEntries = 5
    /// A preview is fetched again after this long, or whenever the Devices screen is reopened.
    static let refreshInterval: TimeInterval = 600

    struct Entry: Codable, Equatable, Sendable {
        var id: String
        var title: String
        var author: String
        var format: String
        var progress: Double
        /// File name of the stored cover inside the device's preview folder; nil when it had none.
        var coverFile: String?

        var isInProgress: Bool { progress > 0 && progress < 1 }
    }

    var deviceID: String
    var totalBooks: Int
    var entries: [Entry]
    var fetchedAt: Date

    /// Keeps the first five books in the order the device sent them (its Library order).
    static func make(deviceID: String, books: [RemoteBook], fetchedAt: Date) -> DevicePreview {
        let entries = books.prefix(maxEntries).map {
            Entry(id: $0.id, title: $0.title, author: $0.author, format: $0.format, progress: $0.progress, coverFile: nil)
        }
        return DevicePreview(deviceID: deviceID, totalBooks: books.count, entries: Array(entries), fetchedAt: fetchedAt)
    }

    static func shouldRefresh(last: Date?, now: Date, screenReopened: Bool) -> Bool {
        guard let last, !screenReopened else { return true }
        return now.timeIntervalSince(last) >= refreshInterval
    }
}
```

- [ ] **Step 4: Run the tests**

Run the test command. Expected: `Test run with 70 tests in 9 suites passed`, `TEST SUCCEEDED`.

- [ ] **Step 5: Write `DevicePreviewStore.swift`**

```swift
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Device previews on disk: Application Support/DevicePreviews/<device id>/preview.json plus cover JPEGs.
@MainActor
final class DevicePreviewStore {
    static let shared = DevicePreviewStore()
    /// Covers are stored with their long side at most this many pixels.
    static let coverLongSide: CGFloat = 400

    private var cache: [String: DevicePreview] = [:]

    private var root: URL {
        URL.applicationSupportDirectory.appending(path: "DevicePreviews", directoryHint: .isDirectory)
    }

    private func folder(_ deviceID: String) -> URL {
        // Device ids are random identifiers; keep only safe characters in the folder name.
        let safe = String(deviceID.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" })
        return root.appending(path: safe.isEmpty ? "unknown" : safe, directoryHint: .isDirectory)
    }

    func preview(for deviceID: String) -> DevicePreview? {
        if let cached = cache[deviceID] { return cached }
        let url = folder(deviceID).appending(path: "preview.json")
        guard let data = try? Data(contentsOf: url),
              let preview = try? JSONDecoder().decode(DevicePreview.self, from: data) else { return nil }
        cache[deviceID] = preview
        return preview
    }

    func coverURL(deviceID: String, entry: DevicePreview.Entry) -> URL? {
        entry.coverFile.map { folder(deviceID).appending(path: $0) }
    }

    /// Replaces the device's preview in one step: writes a new folder, then swaps it in.
    func save(_ preview: DevicePreview, covers: [String: Data]) {
        var preview = preview
        let fm = FileManager.default
        let target = folder(preview.deviceID)
        let staging = root.appending(path: ".staging-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            for i in preview.entries.indices {
                guard let data = covers[preview.entries[i].id], let jpeg = Self.downscaledJPEG(data) else { continue }
                let name = "cover-\(i).jpg"
                try jpeg.write(to: staging.appending(path: name))
                preview.entries[i].coverFile = name
            }
            try JSONEncoder().encode(preview).write(to: staging.appending(path: "preview.json"))
            if fm.fileExists(atPath: target.path) {
                _ = try fm.replaceItemAt(target, withItemAt: staging)
            } else {
                try fm.moveItem(at: staging, to: target)
            }
            cache[preview.deviceID] = preview
        } catch {
            try? fm.removeItem(at: staging)
        }
    }

    func remove(deviceID: String) {
        cache[deviceID] = nil
        try? FileManager.default.removeItem(at: folder(deviceID))
    }

    private static func downscaledJPEG(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: coverLongSide,
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}
```

- [ ] **Step 6: Serve books in Library order**

In `LibraryStore.radarBooks()` (`LibraryRadarProvider.swift`), fetch without a title sort and order with the Library's opened-first rule:

```swift
        let books = (try? context.fetch(FetchDescriptor<Book>())) ?? []
        return books.sorted(by: LibraryShelf.openedFirst).compactMap { book in
```

The comparator is `private static func openedFirst<B: ShelfBook>(_ a: B, _ b: B) -> Bool` at `LibraryShelf.swift:54`: drop `private` so it is internal. Keep it generic and in its `nonisolated` type, since the file is in the test bundle.

- [ ] **Step 7: Run tests and both builds**

Expected: 70 tests pass; `BUILD SUCCEEDED` twice; no new warnings.

- [ ] **Step 8: Commit**

```bash
git add Lukusali/Radar/DevicePreview.swift Lukusali/Radar/DevicePreviewStore.swift Tests/RadarKitTests/DevicePreviewTests.swift project.yml Lukusali.xcodeproj/project.pbxproj Lukusali/Radar/LibraryRadarProvider.swift Lukusali/Library/LibraryShelf.swift
git commit -m "Remember each linked device's first five books" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 7: Fetch previews and show device cards

Spec: "Part 2 → Fetching", "Card".

**Plan refinement:** the Radar protocol carries no device model, and the protocol must not change, so the card's subtitle shows only "<count> books" instead of "<model> · <count> books".

**Files:**
- Modify: `Lukusali/Radar/PeerService.swift`. Add preview fetching; remove the preview on unlink.
- Modify: `Lukusali/Radar/RadarViews.swift`. Replace `DeviceRow` usage in `DevicesView` with `DeviceCard`; add the link hint row.

**Interfaces:**
- Consumes:
  - `DevicePreview`, `DevicePreviewStore` (Task 6);
  - `IconTile`, `readingRoomCard`, `ShelfLedge`, `OpenBookCover`, `hardbackFinish` (Tasks 1–2);
  - `PeerService.openSession(to:)`, `RadarClient.list(_ session:) async throws -> [RemoteBook]` and `RadarClient.cover(_ session:, bookID:) async throws -> Data?` (`RadarKit/ServerClient.swift:85,94`).
- Produces:
  - `PeerService.previews: [String: DevicePreview]`, observable and keyed by device id;
  - `PeerService.refreshPreviews(screenReopened: Bool)`;
  - `struct DeviceCard: View`.

- [ ] **Step 1: Add preview state and fetching to `PeerService`**

Add to `PeerService`:

```swift
    /// Each linked device's remembered first five books, by device id.
    private(set) var previews: [String: DevicePreview] = [:]
    @ObservationIgnored private var previewTasks: [String: Task<Void, Never>] = [:]

    /// Fetches the preview of every linked device that is nearby and due for one.
    func refreshPreviews(screenReopened: Bool) {
        for link in linked {
            if previews[link.id] == nil { previews[link.id] = DevicePreviewStore.shared.preview(for: link.id) }
            guard nearby.contains(where: { $0.id == link.id }), previewTasks[link.id] == nil,
                  DevicePreview.shouldRefresh(last: previews[link.id]?.fetchedAt, now: .now, screenReopened: screenReopened)
            else { continue }
            previewTasks[link.id] = Task { [weak self] in
                await self?.fetchPreview(link.id)
                self?.previewTasks[link.id] = nil
            }
        }
    }

    /// Lists the device's books and fetches the first five covers, one at a time.
    /// A failure keeps the previous preview.
    private func fetchPreview(_ id: String) async {
        guard let session = try? await openSession(to: id) else { return }
        defer { Task { await session.close() } }
        guard await session.peer.version <= RadarProtocol.version,
              let books = try? await RadarClient.list(session) else { return }
        let preview = DevicePreview.make(deviceID: id, books: books, fetchedAt: .now)
        var covers: [String: Data] = [:]
        for entry in preview.entries {
            if Task.isCancelled { return }
            if let data = try? await RadarClient.cover(session, bookID: entry.id) { covers[entry.id] = data }
        }
        DevicePreviewStore.shared.save(preview, covers: covers)
        previews[id] = DevicePreviewStore.shared.preview(for: id) ?? preview
    }
```

Then:
- In `devicesScreenAppeared()`, after its existing body, call `refreshPreviews(screenReopened: true)`.
- In `update(_ results:)`, where `nearby` is reassigned, call `refreshPreviews(screenReopened: false)` if `devicesScreens > 0`.
- In `unlink(_:)`, add the following after `linked = store.all()`:

```swift
        previewTasks.removeValue(forKey: id)?.cancel()
        previews[id] = nil
        DevicePreviewStore.shared.remove(deviceID: id)
```

- [ ] **Step 2: Add `DeviceCard` to `RadarViews.swift`**

```swift
/// A linked device with its first five books. Away devices show the remembered covers, dimmed.
struct DeviceCard: View {
    let link: LinkedDevice
    let isNearby: Bool
    let preview: DevicePreview?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                IconTile("laptopcomputer.and.iphone", selected: isNearby, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(link.name).font(.headline).foregroundStyle(isNearby ? .primary : .secondary)
                    if let preview {
                        Text("\(preview.totalBooks) books").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                StatusPill(isNearby: isNearby)
            }
            HStack(alignment: .bottom, spacing: 10) {
                if let entries = preview?.entries, !entries.isEmpty {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        cover(entry).frame(width: 52)
                    }
                } else {
                    ForEach(0..<5, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .aspectRatio(0.68, contentMode: .fit).frame(width: 52)
                    }
                }
            }
            .opacity(isNearby ? 1 : 0.4)
            ShelfLedge()
            HStack {
                footerText.font(.caption.weight(.medium)).lineLimit(1)
                Spacer()
                if isNearby {
                    Text("Browse").font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
            }
        }
        .padding(18)
        .readingRoomCard(radius: 26)
    }

    @ViewBuilder private func cover(_ entry: DevicePreview.Entry) -> some View {
        let face = Color.clear.aspectRatio(0.68, contentMode: .fit)
            .overlay {
                if let url = DevicePreviewStore.shared.coverURL(deviceID: link.id, entry: entry),
                   let img = CoverCache.shared.image(for: url.path, data: try? Data(contentsOf: url)) {
                    Image(decorative: img, scale: 1).resizable().scaledToFill()
                } else {
                    GeneratedCover(title: entry.title, author: entry.author, format: BookFormat(rawValue: entry.format) ?? .txt)
                }
            }
            .hardbackFinish()
        if entry.id == preview?.entries.first?.id && entry.isInProgress {
            OpenBookCover { face }
        } else {
            face
        }
    }

    private var footerText: Text {
        if !isNearby {
            if let preview {
                return Text("Last seen \(preview.fetchedAt.formatted(.relative(presentation: .named)))").foregroundStyle(.secondary)
            }
            return Text("Not nearby").foregroundStyle(.secondary)
        }
        if let first = preview?.entries.first, first.isInProgress {
            return Text("Reading “\(first.title)” · \(Formatters.percent(first.progress))").foregroundStyle(ReadingRoom.accent)
        }
        return Text("\(preview?.totalBooks ?? 0) books").foregroundStyle(.secondary)
    }
}

private struct StatusPill: View {
    let isNearby: Bool
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(isNearby ? ReadingRoom.positive : Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
                .shadow(color: isNearby ? ReadingRoom.positive.opacity(0.8) : .clear, radius: 3)
            Text(isNearby ? "Nearby" : "Not nearby").font(.caption.weight(.medium)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background((isNearby ? ReadingRoom.positive : Color.secondary).opacity(0.14), in: Capsule())
    }
}
```

Check the exact `CoverCache.shared.image(for:data:)` signature in the code (it is used in `BookCoverView`) and match it.

- [ ] **Step 3: Lay out `DevicesView` with cards**

Replace the `List { … }` body of `DevicesView` with a `ScrollView`. Keep:
- the denied-network section, as a card at the top;
- the "Ready to Link" buttons;
- the context menu and the Unlink action (now on the card's `.contextMenu`);
- the toolbar, `onAppear` and `onDisappear`.

```swift
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if radar.localNetworkDenied { LocalNetworkDeniedView().padding(16).readingRoomCard() }
                Text("My Devices").font(.title2.bold())
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 18, alignment: .top)], spacing: 18) {
                    ForEach(radar.linked) { link in
                        let isNearby = radar.nearby.contains { $0.id == link.id }
                        let card = DeviceCard(link: link, isNearby: isNearby, preview: radar.previews[link.id])
                        Group {
                            if isNearby {
                                NavigationLink { DeviceLibraryView(peerID: link.id, name: link.name) } label: { card }
                                    .buttonStyle(.plain)
                            } else {
                                card
                            }
                        }
                        .contextMenu {
                            Button("Unlink", systemImage: "link.badge.minus", role: .destructive) { radar.unlink(link.id) }
                        }
                    }
                }
                // Ready to Link: keep the existing filter and Button(…) { radar.startJoin(to: peer) } rows here, styled with readingRoomCard().
                Button { radar.startLinking() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus").foregroundStyle(ReadingRoom.accent)
                        Text("Link another device — open Lukusali on it and keep both close together.")
                            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(16)
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(radar.joiningPeerName != nil)
            }
            .padding()
        }
```

The "Ready to Link" comment line in that block is an instruction to the implementer, not code to keep. Move the existing `ready` filter and its `ForEach` there, using the same button actions. Delete the comment.

iOS swipe-to-unlink is lost with the `List`; the context menu (long press) keeps Unlink reachable. `DeviceRow` stays, because Settings → Linked Devices may use it; delete it only if nothing else uses it.

- [ ] **Step 4: Run tests and both builds**

Expected: 70 tests pass; `BUILD SUCCEEDED` twice; no new warnings.

- [ ] **Step 5: Commit**

```bash
git add Lukusali/Radar/PeerService.swift Lukusali/Radar/RadarViews.swift
git commit -m "Show each linked device's first five books on the Devices screen" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

## Part 3. Reading tracking and the Today card

### Task 8: Reading arithmetic, model and storage

Spec: "Part 3 → Model", "Counting".

**Plan refinement of the spec's page rule.** Engines report position changes, not gestures, so a page is counted from progress changes:

- A change counts as one page when progress grows by more than 0 and at most `ReadingMath.maxPageStep` (0.02, which is 2% of the book).
- Larger forward jumps, such as the contents or search, and any move backward count nothing.
- In EPUB scroll mode, changes less than 2 seconds apart are merged into one page.

**Files:**
- Create: `Lukusali/Reader/ReadingMath.swift` (pure, `nonisolated`, compiled into RadarKitTests)
- Create: `Tests/RadarKitTests/ReadingMathTests.swift`
- Modify: `project.yml`: add `- path: Lukusali/Reader/ReadingMath.swift` under `RadarKitTests.sources`.
- Modify: `Lukusali/Models/Models.swift`: add the `ReadingDay` model; add `Book.readSeconds: Double = 0` and `Book.readProgress: Double = 0`.
- Modify: `Lukusali/App/LukusaliApp.swift`: add `ReadingDay.self` to the schema.
- Modify: `Lukusali/Library/LibraryStore.swift`: reading activity helpers.

**Interfaces:**
- Produces:
  - `ReadingMath.split(start: Date, end: Date, calendar: Calendar) -> [(day: Date, seconds: Int)]`.
  - `ReadingMath.idleCutoff: TimeInterval` (= 300).
  - `ReadingMath.countedEnd(start: Date, lastInput: Date, now: Date) -> Date`.
  - `ReadingMath.isPageStep(from: Double, to: Double) -> Bool`.
  - `ReadingMath.maxPageStep`.
  - `ReadingMath.timeLeft(progress: Double, readSeconds: Double, readProgress: Double) -> TimeInterval?`.
  - `ReadingMath.week(days: [Date: (seconds: Int, pages: Int)], today: Date, calendar: Calendar) -> [(day: Date, seconds: Int, pages: Int)]`, returning 7 entries, oldest first.
  - `@Model final class ReadingDay { var day: Date; var seconds: Int; var pages: Int }`.
  - `LibraryStore.addReading(seconds: [(day: Date, seconds: Int)], pages: Int, pagesDay: Date)`.
  - `LibraryStore.addReadingSpeed(_ book: Book, seconds: Double, progress: Double)`.
  - `LibraryStore.clearReadingActivity()`.

- [ ] **Step 1: Write the failing tests**

`Tests/RadarKitTests/ReadingMathTests.swift`:

```swift
import Foundation
import Testing

private var utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()

private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
    utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
}

@Suite struct ReadingMathTests {
    @Test func spanInsideOneDayIsOneEntry() {
        let parts = ReadingMath.split(start: date(20, 10), end: date(20, 10, 30), calendar: utc)
        #expect(parts.count == 1)
        #expect(parts[0].day == date(20, 0) && parts[0].seconds == 1800)
    }

    @Test func spanAcrossMidnightIsSplit() {
        let parts = ReadingMath.split(start: date(20, 23, 50), end: date(21, 0, 15), calendar: utc)
        #expect(parts.map(\.seconds) == [600, 900])
        #expect(parts.map(\.day) == [date(20, 0), date(21, 0)])
    }

    @Test func emptyOrBackwardSpanGivesNothing() {
        #expect(ReadingMath.split(start: date(20, 10), end: date(20, 10), calendar: utc).isEmpty)
        #expect(ReadingMath.split(start: date(20, 10), end: date(20, 9), calendar: utc).isEmpty)
    }

    @Test func idleTimeAfterFiveMinutesIsNotCounted() {
        let start = date(20, 10)
        #expect(ReadingMath.countedEnd(start: start, lastInput: date(20, 10, 2), now: date(20, 10, 4)) == date(20, 10, 4))
        #expect(ReadingMath.countedEnd(start: start, lastInput: date(20, 10, 2), now: date(20, 10, 30)) == date(20, 10, 7))
    }

    @Test func smallForwardStepsArePages() {
        #expect(ReadingMath.isPageStep(from: 0.40, to: 0.401))
        #expect(ReadingMath.isPageStep(from: 0.40, to: 0.42))
        #expect(!ReadingMath.isPageStep(from: 0.40, to: 0.43))
        #expect(!ReadingMath.isPageStep(from: 0.40, to: 0.39))
        #expect(!ReadingMath.isPageStep(from: 0.40, to: 0.40))
    }

    @Test func timeLeftNeedsTenMinutesAndTwoPercent() {
        #expect(ReadingMath.timeLeft(progress: 0.5, readSeconds: 599, readProgress: 0.1) == nil)
        #expect(ReadingMath.timeLeft(progress: 0.5, readSeconds: 3600, readProgress: 0.019) == nil)
        // 1 hour for 10%: half the book left takes 5 hours.
        #expect(ReadingMath.timeLeft(progress: 0.5, readSeconds: 3600, readProgress: 0.1) == 18000)
    }

    @Test func weekHasSevenDaysOldestFirstWithZerosFilled() {
        let today = date(21, 15)
        let week = ReadingMath.week(days: [date(21, 0): (seconds: 1920, pages: 41), date(19, 0): (seconds: 600, pages: 9)],
                                    today: today, calendar: utc)
        #expect(week.count == 7)
        #expect(week.first?.day == date(15, 0) && week.last?.day == date(21, 0))
        #expect(week.last?.seconds == 1920 && week.last?.pages == 41)
        #expect(week[4].seconds == 600 && week[5].seconds == 0)
    }
}
```

- [ ] **Step 2: Create the stub, list it in `project.yml`, and run the tests**

Create `Lukusali/Reader/ReadingMath.swift` containing only `import Foundation`. Add it under `RadarKitTests.sources`:

```yaml
      - path: Lukusali/Reader/ReadingMath.swift
```

Run the test command. Expected: FAIL, with "cannot find 'ReadingMath' in scope".

- [ ] **Step 3: Write `ReadingMath.swift`**

```swift
import Foundation

/// Pure arithmetic for reading activity: days, idle time, page steps and time left.
nonisolated enum ReadingMath {
    /// After this long without input, reading time stops counting.
    static let idleCutoff: TimeInterval = 300
    /// A forward move of at most this much of the book counts as one page; more is a jump.
    static let maxPageStep = 0.02
    /// Time left is shown once this much has been read while counting.
    static let minSpeedSeconds: Double = 600
    static let minSpeedProgress = 0.02

    /// Splits a span of reading into whole seconds per local day.
    static func split(start: Date, end: Date, calendar: Calendar) -> [(day: Date, seconds: Int)] {
        guard end > start else { return [] }
        var parts: [(day: Date, seconds: Int)] = []
        var cursor = start
        while cursor < end {
            let day = calendar.startOfDay(for: cursor)
            let next = calendar.date(byAdding: .day, value: 1, to: day) ?? end
            let stop = min(next, end)
            let seconds = Int(stop.timeIntervalSince(cursor).rounded())
            if seconds > 0 { parts.append((day: day, seconds: seconds)) }
            cursor = stop
        }
        return parts
    }

    /// The end of the counted span: now, or the idle cut-off after the last input, whichever is earlier.
    static func countedEnd(start: Date, lastInput: Date, now: Date) -> Date {
        max(start, min(now, lastInput.addingTimeInterval(idleCutoff)))
    }

    static func isPageStep(from old: Double, to new: Double) -> Bool {
        let step = new - old
        return step > 0 && step <= maxPageStep + 1e-9
    }

    /// Seconds left at the speed measured so far, or nil until enough has been read.
    static func timeLeft(progress: Double, readSeconds: Double, readProgress: Double) -> TimeInterval? {
        guard readSeconds >= minSpeedSeconds, readProgress >= minSpeedProgress, progress < 1 else { return nil }
        return (1 - progress) * readSeconds / readProgress
    }

    /// The last seven days, oldest first, with days without reading as zeros.
    static func week(days: [Date: (seconds: Int, pages: Int)], today: Date, calendar: Calendar) -> [(day: Date, seconds: Int, pages: Int)] {
        let end = calendar.startOfDay(for: today)
        return (0..<7).reversed().compactMap { back in
            guard let day = calendar.date(byAdding: .day, value: -back, to: end) else { return nil }
            let value = days[day]
            return (day: day, seconds: value?.seconds ?? 0, pages: value?.pages ?? 0)
        }
    }
}
```

- [ ] **Step 4: Run the tests**

Run the test command. Expected: `Test run with 77 tests in 10 suites passed`.

- [ ] **Step 5: Add the model and the store helpers**

In `Models.swift`, after the `Book` class, add:

```swift
/// Reading on this device for one local day. Never synced or sent anywhere.
@Model
final class ReadingDay {
    @Attribute(.unique) var day: Date
    var seconds: Int
    var pages: Int

    init(day: Date, seconds: Int = 0, pages: Int = 0) {
        self.day = day
        self.seconds = seconds
        self.pages = pages
    }
}
```

In `Book`, after `positionNote` (Task 4), add:

```swift
    /// Seconds spent and progress covered while reading time was counted; give the reading speed.
    var readSeconds: Double = 0
    var readProgress: Double = 0
```

In `LukusaliApp.init`, add `ReadingDay.self` to the `Schema([...])` list.

In `LibraryStore` (`LibraryStore.swift`), add:

```swift
    // MARK: Reading activity

    private func readingDay(_ day: Date) -> ReadingDay {
        if let existing = try? context.fetch(FetchDescriptor<ReadingDay>(predicate: #Predicate { $0.day == day })).first {
            return existing
        }
        let created = ReadingDay(day: day)
        context.insert(created)
        return created
    }

    /// Adds counted seconds (already split by day) and pages read.
    func addReading(seconds: [(day: Date, seconds: Int)], pages: Int, pagesDay: Date) {
        for part in seconds { readingDay(part.day).seconds += part.seconds }
        if pages > 0 { readingDay(pagesDay).pages += pages }
        try? context.save()
    }

    func addReadingSpeed(_ book: Book, seconds: Double, progress: Double) {
        guard seconds > 0 else { return }
        book.readSeconds += seconds
        book.readProgress += max(0, progress)
        try? context.save()
    }

    /// Deletes all reading activity and every book's reading speed.
    func clearReadingActivity() {
        try? context.delete(model: ReadingDay.self)
        for book in (try? context.fetch(FetchDescriptor<Book>())) ?? [] {
            book.readSeconds = 0
            book.readProgress = 0
        }
        try? context.save()
    }
```

`context` is the store's model context. Use the property the file already uses (for example, the one in `radarBooks()`).

- [ ] **Step 6: Run tests and both builds**

Expected: 77 tests pass; `BUILD SUCCEEDED` twice; no new warnings.

- [ ] **Step 7: Commit**

```bash
git add Lukusali/Reader/ReadingMath.swift Tests/RadarKitTests/ReadingMathTests.swift project.yml Lukusali.xcodeproj/project.pbxproj Lukusali/Models/Models.swift Lukusali/App/LukusaliApp.swift Lukusali/Library/LibraryStore.swift
git commit -m "Add reading activity arithmetic and storage" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 9: Count reading in the reader, and Clear Reading Activity

Spec: "Part 3 → Counting", "Privacy".

**Files:**
- Create: `Lukusali/Reader/ReadingTracker.swift`
- Modify: `Lukusali/Reader/ReaderView.swift`: create and feed the tracker.
- Modify: `Lukusali/Settings/SettingsView.swift`: add the Reading Activity section.
- Modify: `docs/privacy.md` ("What stays on your device") and `docs/appstore/listing.md` (privacy notes, if it has a matching paragraph).

**Interfaces:**
- Consumes:
  - `ReadingMath`;
  - `LibraryStore.addReading(seconds:pages:pagesDay:)`, `addReadingSpeed(_:seconds:progress:)` and `clearReadingActivity()` (Task 8).
- Produces: `@MainActor final class ReadingTracker` with:
  - `init(book: Book, progress: Double, isScrollMode: Bool)`;
  - `func input()`;
  - `func progressChanged(to: Double)`;
  - `func pause()`;
  - `func resume()`;
  - `func flush()`.

- [ ] **Step 1: Create `ReadingTracker.swift`**

```swift
import Foundation

/// Counts reading time and pages for the open book while it is on screen.
/// Time stops counting after five idle minutes and is saved when counting pauses or the reader closes.
@MainActor
final class ReadingTracker {
    private let book: Book
    private let isScrollMode: Bool
    private var spanStart: Date?
    private var lastInput = Date.now
    private var lastProgress: Double
    private var spanStartProgress: Double
    private var pages = 0
    private var lastPageAt = Date.distantPast
    private var idleTimer: Timer?

    init(book: Book, progress: Double, isScrollMode: Bool) {
        self.book = book
        self.isScrollMode = isScrollMode
        self.lastProgress = progress
        self.spanStartProgress = progress
    }

    /// Any reader input: a page turn, scroll, tap or key. Starts or extends counting.
    func input() {
        lastInput = .now
        if spanStart == nil {
            spanStart = .now
            spanStartProgress = lastProgress
        }
        scheduleIdleCheck()
    }

    func progressChanged(to progress: Double) {
        defer { lastProgress = progress }
        guard ReadingMath.isPageStep(from: lastProgress, to: progress) else { return }
        // In scroll mode a page is a burst of small moves; merge moves closer than 2 seconds.
        if isScrollMode && Date.now.timeIntervalSince(lastPageAt) < 2 { lastPageAt = .now; return }
        lastPageAt = .now
        pages += 1
        input()
    }

    /// The scene left the foreground or the reader is closing.
    func pause() { flush() }

    func resume() { input() }

    /// Saves the counted span and pages, then stops counting until the next input.
    func flush() {
        idleTimer?.invalidate()
        idleTimer = nil
        let now = Date.now
        var parts: [(day: Date, seconds: Int)] = []
        var counted: TimeInterval = 0
        if let start = spanStart {
            let end = ReadingMath.countedEnd(start: start, lastInput: lastInput, now: now)
            parts = ReadingMath.split(start: start, end: end, calendar: .current)
            counted = end.timeIntervalSince(start)
        }
        if !parts.isEmpty || pages > 0 {
            LibraryStore.shared.addReading(seconds: parts, pages: pages, pagesDay: Calendar.current.startOfDay(for: now))
            LibraryStore.shared.addReadingSpeed(book, seconds: counted, progress: lastProgress - spanStartProgress)
        }
        spanStart = nil
        pages = 0
        spanStartProgress = lastProgress
    }

    private func scheduleIdleCheck() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: ReadingMath.idleCutoff, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
    }
}
```

- [ ] **Step 2: Feed the tracker from `ReaderView`**

In `ReaderView`:

1. Add `@State private var tracker: ReadingTracker?` and `@Environment(\.scenePhase) private var scenePhase` (if it is not already there).
2. At the end of `begin()`, create the tracker and start counting:

```swift
        let scroll = (engine as? WebReaderController).map { $0.settings.layout != .paged } ?? false
        tracker = ReadingTracker(book: session.book, progress: engine.progress, isScrollMode: scroll)
        tracker?.input()
```

   Check the exact name of the layout setting in `WebReader.swift:189` (`settings.layout == .paged`).

3. Extend the existing `.onChange(of: engine.locator)` so its closure also calls `tracker?.progressChanged(to: engine.progress)`.
4. Call `tracker?.input()` in `handleTap` and in the existing arrow-key `onKeyPress` handlers, before they act.
5. Add:

```swift
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { tracker?.resume() } else { tracker?.pause() }
        }
```

6. In the existing `.onDisappear { … }`, add `tracker?.flush()` first.

- [ ] **Step 3: Add Clear Reading Activity to Settings**

In `SettingsView`, add a section after "Library":

```swift
            Section {
                Button("Clear Reading Activity", role: .destructive) { confirmClearActivity = true }
            } header: {
                Text("Reading Activity")
            } footer: {
                Text("Minutes and pages read are counted on this device only.")
            }
```

Add `@State private var confirmClearActivity = false`, and next to the existing confirmation dialogs:

```swift
        .confirmationDialog("Clear all reading activity?", isPresented: $confirmClearActivity, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { LibraryStore.shared.clearReadingActivity() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Minutes, pages and reading speeds will be deleted from this device.")
        }
```

- [ ] **Step 4: Add the privacy line**

In `docs/privacy.md`, in "What stays on your device", change the first sentence to list "reading time and pages read" after "reading positions". The sentence becomes:

"Your books, reading positions, reading time and pages read, bookmarks, highlights, notes and settings are stored only on your device, inside the app's own storage."

If `docs/appstore/listing.md` has a privacy notes paragraph listing what stays on the device, add the same words there.

- [ ] **Step 5: Run tests and both builds**

Expected: 77 tests pass; `BUILD SUCCEEDED` twice; no new warnings.

- [ ] **Step 6: Commit**

```bash
git add Lukusali/Reader/ReadingTracker.swift Lukusali/Reader/ReaderView.swift Lukusali/Settings/SettingsView.swift docs/privacy.md docs/appstore/listing.md Lukusali.xcodeproj/project.pbxproj
git commit -m "Count minutes and pages read on this device" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 10: Today card and time left

Spec: "Part 3 → Today card"; "Part 1 → Library" (time left).

**Files:**
- Create: `Lukusali/Library/TodayCard.swift`
- Modify: `Lukusali/App/RootView.swift`: pass `AnyView(TodayCard())` as `MacSidebar`'s `footer`.
- Modify: `Lukusali/Library/LibraryViews.swift`:
  - show `TodayCard(compact: true)` under the title on iOS, as the first item of the shelves `VStack` when `showsShelves`;
  - pass `timeLeft` to `ContinueReadingCard` and `NowReadingCard`.

**Interfaces:**
- Consumes:
  - `ReadingDay`, `ReadingMath.week`, `ReadingMath.timeLeft` (Task 8);
  - `readingRoomCard`, `ReadingRoom.accent` (Task 1);
  - `ContinueReadingCard(book:timeLeft:)`, `NowReadingCard(book:timeLeft:)` (Task 4).
- Produces:
  - `struct TodayCard: View { var compact: Bool = false }`;
  - `func timeLeftText(_ book: Book) -> String?`.

- [ ] **Step 1: Create `TodayCard.swift`**

```swift
import SwiftUI
import SwiftData

/// Minutes and pages read today, with bars for the last seven days. Counted on this device only.
struct TodayCard: View {
    /// A single-row layout for the iPhone and iPad Library.
    var compact: Bool = false
    @Query(sort: \ReadingDay.day, order: .reverse) private var days: [ReadingDay]

    private var week: [(day: Date, seconds: Int, pages: Int)] {
        let recent = Dictionary(days.prefix(14).map { ($0.day, (seconds: $0.seconds, pages: $0.pages)) },
                                uniquingKeysWith: { a, _ in a })
        return ReadingMath.week(days: recent, today: .now, calendar: .current)
    }

    var body: some View {
        let week = self.week
        let today = week.last ?? (day: .now, seconds: 0, pages: 0)
        let summary = Text("\(today.seconds / 60) min · \(today.pages) pages").font(.subheadline.weight(.semibold))
        Group {
            if compact {
                HStack(spacing: 12) {
                    Text("Today").font(.caption.weight(.semibold)).foregroundStyle(ReadingRoom.accent)
                    summary
                    Spacer()
                    bars(week).frame(width: 90, height: 20)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Today").font(.caption.weight(.semibold)).foregroundStyle(ReadingRoom.accent)
                    summary
                    bars(week).frame(height: 22)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .readingRoomCard(radius: compact ? 18 : 16)
        .accessibilityElement(children: .combine)
    }

    private func bars(_ week: [(day: Date, seconds: Int, pages: Int)]) -> some View {
        let peak = max(1, week.map(\.seconds).max() ?? 1)
        return HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(week.enumerated()), id: \.offset) { index, day in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(index == week.count - 1 ? ReadingRoom.accent : ReadingRoom.text.opacity(0.2))
                    .frame(maxWidth: .infinity)
                    .frame(height: max(3, 22 * CGFloat(day.seconds) / CGFloat(peak)))
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

/// "3 h 10 min left" at this book's measured reading speed, or nil until it is known.
func timeLeftText(_ book: Book) -> String? {
    guard let seconds = ReadingMath.timeLeft(progress: book.progress, readSeconds: book.readSeconds, readProgress: book.readProgress)
    else { return nil }
    let formatter = DateComponentsFormatter()
    formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute]
    formatter.unitsStyle = .abbreviated
    guard let text = formatter.string(from: seconds) else { return nil }
    return String(localized: "\(text) left")
}
```

- [ ] **Step 2: Place the card and the time left**

- In `RootView.split` (macOS), change `MacSidebar(selection: $selection, footer: nil)` to `MacSidebar(selection: $selection, footer: AnyView(TodayCard()))`.
- In `LibraryView.shelves`, add the card at the top on iOS only:

```swift
        #if os(iOS)
        TodayCard(compact: true).padding(.horizontal)
        #endif
```

- In the same block, change `NowReadingCard(book: first)` to `NowReadingCard(book: first, timeLeft: timeLeftText(first))` and `ContinueReadingCard(book: $0)` to `ContinueReadingCard(book: $0, timeLeft: timeLeftText($0))`.

- [ ] **Step 3: Run tests and both builds**

Expected: 77 tests pass; `BUILD SUCCEEDED` twice; no new warnings.

- [ ] **Step 4: Commit**

```bash
git add Lukusali/Library/TodayCard.swift Lukusali/App/RootView.swift Lukusali/Library/LibraryViews.swift Lukusali.xcodeproj/project.pbxproj
git commit -m "Show today's reading and the time left in a book" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

## After all tasks

- Final whole-branch review against the spec.
- Then a manual run on Mac and iPhone (the user asks for it), with public-domain books only:
  - light and dark appearance;
  - the sidebar cannot be collapsed;
  - device previews appear nearby and stay while away;
  - minutes and pages grow while reading and stop after 5 idle minutes.
