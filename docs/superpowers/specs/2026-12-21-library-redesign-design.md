# Library redesign: shelves, four tabs, no OPDS catalogs

Date: 2026-12-21. Status: approved design, not yet implemented.

## Goal

When the person opens Lukusali, they browse their books like a shelf to choose what to read next. Today the library is one flat cover grid, and navigation differs between iPhone and Mac. After this change the library shows shelves by reading state above the full grid, the same four tabs appear on every device, and the OPDS catalogs are gone.

### In scope

- The Library screen: shelves by state, followed by the full grid.
- Navigation: four tabs (Library, Notes, Devices, Search) on iPhone, iPad and Mac.
- Removing the OPDS catalogs: code, stored data, saved logins, the ATS exception and every mention in the docs.

### Out of scope

- The reader's toolbars and sheets.
- Settings cleanup (reading settings that repeat the Appearance sheet, Linked Devices that repeat the Devices screen).
- The insides of the Notes, Devices and Search screens.
- User-made collections or a "Want to Read" queue. "Not Started" is every book never opened.
- DjVu stays; `Vendor/djvulibre` is untouched.

## Navigation

`RootView` shows four tabs, in this order, on every platform and size class:

| Tab | Screen | Change |
|---|---|---|
| Library | `LibraryView` | New layout (below). |
| Notes | `AnnotationsView` | Renamed from "Bookmarks", since the screen holds bookmarks, highlights and notes. Symbol `note.text`. |
| Devices | `DevicesView` | Now a tab on iPhone too, not only inside Settings. |
| Search | `GlobalSearchView` | Unchanged (`role: .search`). |

On iPad and Mac the sidebar also has a "Sources" section with one item, Folders (`FoldersView`). On iPad it keeps the Settings item it has today. On iPhone Folders is reached from Settings → Library → Folders and from the Library's "+" menu (Add Folder…).

Settings: the gear button at the top leading edge of Library on iPhone (a sheet, as today); ⌘, on Mac (as today); the sidebar item on iPad (as today).

Removed from navigation, with their views deleted:

- Recent (`RecentView`): replaced by the Continue Reading shelf and the "Recently Read" sort.
- Favorites & Tags (`FavoritesView`): favorites become a shelf; tags become a filter on All Books.
- Catalogs (`CatalogsView` and the rest of `Lukusali/OPDS/`).

`AppTab` loses `recent`, `favorites` and `catalogs`. A stored `root.tab` scene value that no longer decodes, or names a removed tab, falls back to Library. The "Devices" link in Settings → Library is removed, since Devices is now a tab. The Linked Devices section in Settings stays (Settings cleanup is out of scope).

## Library

One vertical scroll view. From top to bottom:

### Shelves

Each shelf is a horizontal row of covers that scrolls sideways.

| Shelf | Books | Order |
|---|---|---|
| Continue Reading | `progress > 0 && !isFinished` | `lastOpenedAt`, newest first |
| Favorites | `isFavorite` | `lastOpenedAt`, newest first; never-opened books last, newest `addedAt` first |
| Not Started | `progress == 0 && !isFinished` | `addedAt`, newest first |
| Finished | `isFinished` | `lastOpenedAt`, newest first; never-opened books last |

- Continue Reading uses larger covers, each with a progress bar and a percentage. Tapping a cover opens the book.
- The other shelves have a header with the shelf name and a count ("Not Started 34 ›"). Tapping the header pushes the whole shelf as a grid: the existing `LibraryView` with `fixedFilter` set and the shelf's name as title, with sort and view options but no shelves.
- A shelf shows at most 20 books. Its header link reaches the rest.
- A shelf is hidden when it is empty.
- A shelf is hidden when it holds every book in the library (for example, a new library where nothing is started), so it never repeats the grid below.
- Shelf membership and order live in one small type, `LibraryShelf`, separate from SwiftUI views, so the rules are in one place.

### All Books

Directly below the shelves, in the same scroll view: a section header "All Books" and today's grid (`BookGrid`) or list (`BookList`).

- The header carries visible controls instead of today's single toolbar menu: Sort (today's `LibrarySort` options and Ascending), Filter (state, format, tag; today's `LibraryFilter`) and View (grid or list).
- Settings stored in `@AppStorage` (`library.grid`, `library.sort`, `library.ascending`) keep their keys.

### Search

The Library's search field stays. While it holds text the shelves are hidden and only the matching books show, in the All Books grid or list. Clearing the field brings the shelves back.

### Toolbar

- iPhone: gear (leading) opens Settings; "+" (trailing) is a menu with Import Files… and Add Folder….
- iPad and Mac: "+" with the same two items.
- Rescan Library stays in the Mac command menu (⇧⌘R) and in pull to refresh. It leaves the toolbar.

### Unchanged

The book context menu (Mark as Finished now moves a book between shelves), file drop on Mac, the scanning indicator, and the error alert. The empty-library screen keeps its Import Books button; its text no longer mentions catalogs, and it gains an Add Folder button.

## Removing OPDS catalogs

### Code

- Delete `Lukusali/OPDS/` (`OPDS.swift`, `OPDSViews.swift`, `OPDSCredentials.swift`).
- Delete `seedCatalogsIfNeeded` and `replaceRetiredCatalogs` from `LibraryStore`.
- Remove catalog references from `RootView`, `SettingsView` and the empty-library text.
- Books already downloaded from catalogs stay in the library as ordinary books.

### Stored data

- `OPDSCatalog` stays in the SwiftData schema as an unused model, with a comment saying why. Dropping it from the schema would force a store migration; if that failed, `LukusaliApp` would fall back to an in-memory store and the person would see an empty library. Keeping one dead class is cheaper than that risk.
- On the first launch of the new version, once (a `UserDefaults` flag): delete every `OPDSCatalog` row, and delete every Keychain item with service `app.lukusali.reader.opds`. Logins for a feature that no longer exists should not linger.
- Settings backup: `SettingsBackup.catalogs` becomes optional. Old backup files still import, and their catalogs are ignored. New backups are written without the field.

### App Transport Security

`NSAllowsArbitraryLoads` exists only because user-added catalogs are often served over plain HTTP. Remove it from both the iOS and macOS Info settings in `project.yml` (and the generated plists). The radar uses Network.framework, which ATS does not cover; no other code uses `http://`. Keep `com.apple.security.network.client` on Mac: the radar needs it.

### Docs

- `README.md`: remove the Catalogs feature section, the catalog screenshots and the `Lukusali/OPDS` row.
- `docs/privacy.md`: remove the "Catalogs (OPDS)" and "Catalog logins" items.
- `docs/appstore/listing.md`: update the English and Russian descriptions and subtitles, drop `opds` and `gutenberg` from the keywords, and update the age-rating note.
- App Review notes: today they say to open Catalogs → Project Gutenberg. Replace with steps that import an EPUB from Files, with a public-domain sample attached.
- Replace the catalog screenshots (`docs/appstore/iphone/6-catalogs.jpg`, `ipad/4-catalogs.jpg`, `mac/5-catalogs.jpg`, and the README copies). New screenshots use public-domain books only and are taken only when the person asks for the app to be run.

## Testing

- Build iOS and macOS with no errors and no new Swift 6 warnings. The macOS build gets `DEVELOPMENT_TEAM` on the command line; it is never committed.
- Run the RadarKit tests (not hosted). Do not run the hosted app tests and do not add new ones: they run inside the app, which uses the person's real library container.
- Read `LibraryShelf` against the table above.
- A search for `OPDS|Catalog` in `Lukusali/` finds only the retained `OPDSCatalog` model and the one-time cleanup.
- Manual check, only when the person asks for the app to be run: shelves on iPhone and Mac; an empty library; a library where nothing is started; Library search; a shelf header opening its grid; first launch after updating with a removed tab stored; books once downloaded from catalogs still present.
