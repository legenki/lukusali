# Reading Room: look, device previews and reading tracking

Date: 2026-12-21
Mockups: Figma file "Lukusali — Sidebar & Devices", page "v2 — Reading Room" (approved).

## Goal

Give Lukusali its own look while keeping Apple's native structure, show what each linked device holds, and record how much is read each day.

The work has three parts, built in this order. Each part can ship on its own.

1. Reading Room style: palette, icon tiles, Mac sidebar, covers, books in progress, Notes.
2. Device previews: the first five books of each linked device, remembered while it is away.
3. Reading tracking: minutes and pages per day, shown on a Today card.

## Global constraints

- Platforms: iOS, iPadOS and macOS 26, SwiftUI, Swift 6. The app module defaults to MainActor isolation.
- Apple structure stays native: navigation, tab bar, toolbars, sheets, lists, Liquid Glass.
- No new dependencies. The Radar protocol does not change.
- The reader screens (EPUB, PDF, DjVu, comics) keep their own reading themes. This work does not restyle them.
- Light and dark: the app follows the system appearance. Each Reading Room colour has a dark and a light value.
- Fonts: SF Pro for interface text. New York for quotes in Notes.
- Reading data stays on the device: no sync and no sharing.
- Tests: pure logic goes into files compiled into the non-hosted RadarKitTests bundle (marked `nonisolated`). No hosted app tests.

## Part 1. Reading Room style

### Palette

A `ReadingRoom` colour set, defined in code as dark and light pairs:

| Role | Dark | Light |
|---|---|---|
| Background top | #221B16 | #F7F1E7 |
| Background bottom | #120E0B | #EFE6D8 |
| Glow (top right) | #E8A85C at 16% | #E8A85C at 14% |
| Text | #F3EBDD | #2A211B |
| Secondary text | Text at 55% | Text at 60% |
| Accent (amber) | #E8A85C | #B8732E |
| Accent deep (terracotta) | #C8643C | #A9522E |
| Positive (sage) | #A8D08D | #5E7F4C |
| Neutral tile | #A0907F → #5E5047 | #B3A493 → #7A6B5E |
| Glass fill | #FFF4E6 at 7% | #FFFFFF at 55% |
| Glass stroke | #FFF4E6 at 12% | #2A211B at 8% |

- The app's tint becomes Accent.
- Library, Notes, Devices, Search, Folders and Settings use the background: a vertical gradient plus a soft radial glow in the top-right corner.
- Cards use a glass surface: Glass fill, a 1 pt Glass stroke and continuous corners (22–26 pt).

### Icon tiles

- An `IconTile` view draws an SF Symbol in Text colour on a 26 pt rounded square (8 pt radius).
- The square has a vertical gradient: amber to terracotta when selected, the neutral tile gradient otherwise.
- It also has a thin light inner edge and a small shadow.
- Used in the Mac sidebar, in device cards and in the Settings rows.
- The iOS and iPadOS tab bar is drawn by the system and cannot show gradient tiles. It keeps plain SF Symbols, tinted Accent when selected.

### Mac sidebar

- On macOS the root becomes a `NavigationSplitView`. The sidebar is always shown and its toggle button is removed (`.toolbar(removing: .sidebarToggle)`), so the sidebar cannot be collapsed.
- The sidebar holds these rows, each an icon tile and a label:
  - Library, Notes, Devices, Search;
  - a "Sources" section with Folders.
- Library, Notes and Devices show a count on the right: books, highlights and linked devices.
- The selected row has an amber wash and a thin amber stroke.
- The sidebar keeps the system's floating Liquid Glass look; it is not drawn by hand.
- The Today card (Part 3) sits at the bottom of the sidebar.
- The selected destination is stored in scene storage, as today.
- iOS and iPadOS keep the current `TabView(.sidebarAdaptable)`.

### Covers

- `BookCover` gains a hardback look, drawn over the cover image or the generated cover:
  - on the left edge, a spine shade 8 pt wide: dark to clear, with a thin highlight line;
  - a diagonal sheen: light at the top left, slightly dark at the bottom right;
  - a two-layer shadow (soft and tight);
  - corners of 2 pt at the spine and 5 pt at the outer edge.
- Under each shelf row there is a ledge: a 3 pt line that fades in and out at both ends and is Accent at 28% in the middle.

### Books in progress

- `OpenBookCover` shows a book that has been started and is not finished (progress > 0 and not finished):
  - behind the cover, a cream page block a little wider than the cover, with fine page-edge lines on the right;
  - a narrow shadow where the cover meets the pages;
  - a terracotta ribbon hanging below the pages.
- It is used:
  - in Continue Reading;
  - on the Now Reading card;
  - for the first book of a device preview, when that book is in progress.
- Everywhere else a book shows the plain cover.

### Library

- **Mac and iPad: Continue Reading.** A row of glass cards. Each card holds:
  - the open book;
  - title and author;
  - a location line in Accent, when the format reports one (for example "Part 2 · Chapter 4");
  - a progress bar with an amber-to-terracotta gradient;
  - "42% · 3 h 10 min left". The time left appears only once Part 3 has a reading speed for that book; until then the line shows the percentage only.
- **iPhone: Now Reading.** One large card for the most recently opened book in progress. It holds a "NOW READING" label, the open book, title, author, progress and a Resume button in the amber gradient.
- The other shelves (Favorites, Not Started, Finished) are unchanged apart from the new covers and the ledge.
- The All Books grid and list are unchanged apart from the covers.
- Section headers: a bold title, then a count, then "See All" in Accent.

### Devices

- The Devices screen changes as described in Part 2.

### Notes

- Each book's highlights are grouped under a small cover with title and author.
- Each highlight is a glass card:
  - a 4 pt colour bar in the highlight's colour on the left;
  - the quote in New York italic, line height 140%;
  - if there is a note, it sits in a plaque tinted with the highlight colour;
  - the location and page in secondary text.
- The header reads "34 highlights in 5 books".

## Part 2. Device previews

### Fetching

When a linked device is seen nearby and the Devices screen is visible, `PeerService` opens a session the same way browsing does. It then:

1. sends `list` and keeps the total count and the first five books in the order received;
2. sends `coverRequest` for those five, one at a time; a missing cover falls back to the generated cover;
3. closes the session.

Further rules:

- Fetches are not repeated more than once every 10 minutes per device, unless the Devices screen is reopened.
- A failed fetch keeps the previous preview.
- On the serving side, `LibraryRadarProvider` lists books in Library order: opened books by last opened, newest first, then the rest by date added. That order already exists as `LibraryShelf.openedFirst`. Older versions of the app may send another order, which is accepted as is.

### Storage

- A `DevicePreview` (Codable) holds:
  - device id;
  - total book count;
  - up to five entries, each with id, title, author, progress and a cover file name;
  - the time it was fetched.
- Previews live under Application Support/DevicePreviews/<device id>/: `preview.json` plus the cover images (JPEG, long side at most 400 px).
- Writing is atomic: write to a temporary folder, then swap it in.
- Unlinking a device deletes its folder.
- Pure parts, compiled into the test bundle: choosing the first five, encoding and decoding, and the 10-minute refresh rule.

### Card

- A glass card per linked device. The header has:
  - a device icon tile;
  - the name;
  - under it, "<model> · <count> books", where the model comes from the device name the peer sends;
  - a status pill: sage dot and "Nearby", or grey and "Not nearby".
- Below the header:
  - the five covers on a ledge; the first is an open book if its progress is between 0 and 1;
  - a footer: "Reading “<title>” · <percent>" in Accent when the first book is in progress, otherwise "<count> books"; and "Browse ›" on the right.
- **Not nearby:**
  - the remembered covers at 40% opacity;
  - the footer reads "Last seen <relative date>";
  - the card does not open;
  - with no preview yet, five empty cover outlines are shown instead.
- **Layout:** cards in a two-column adaptive grid on Mac and iPad, one column on iPhone.
- Below the cards, a dashed hint row: "Link another device — open Lukusali on it and keep both close together." Tapping it starts linking, like the + button.

## Part 3. Reading tracking and the Today card

### Model

`ReadingDay` (SwiftData) holds:

- `day`: the start of the local day;
- `seconds`;
- `pages`.

There is one row per day. It is stored in the app's existing local model container, which does not sync. Adding the model is a lightweight schema change.

### Counting

A `ReadingTracker` is attached to the open reader.

**Time:**

- Time counts while a book is on screen and the scene is active.
- Counting pauses after 5 minutes without input (page turn, scroll, tap, key), and resumes on the next input.
- Time is added in whole seconds when counting pauses, the reader closes or the scene leaves the foreground.
- A span that crosses midnight is split between the two days.

**Pages:**

- Each forward page turn counts as one page.
- In EPUB scroll mode, every full screen of forward scrolling counts as one page.
- Going back, jumping through the contents or search, and opening the book do not count.

**Reading speed:** the tracker also keeps, per book, the seconds spent and the progress covered while counting. Time left is (1 − progress) × seconds ÷ progress covered, shown once 10 minutes and 2% have been read.

The pure logic goes into files compiled into the test bundle: splitting spans across days, the idle cut-off, adding days together and the time-left estimate.

### Today card

The card shows:

- "Today" in Accent;
- "<minutes> min · <pages> pages";
- seven small bars for the last seven days, scaled to the largest day, with today's bar in Accent.

Placement:

- **Mac:** at the bottom of the sidebar.
- **iPhone and iPad:** under the Library title, as a compact glass row.

Tapping the card does nothing in this work.

### Privacy

- Reading data stays on the device. It is not synced, exported or sent.
- Settings gets a "Reading Activity" row with a "Clear Reading Activity" button. The button asks for confirmation, then deletes all `ReadingDay` rows and the per-book speeds.
- The privacy text in the repo (docs/privacy and the App Store listing) gains one line: reading time is counted on the device only.

## Out of scope

- Restyling the reader screens.
- Syncing reading activity between devices, goals and streaks.
- Custom tab bar artwork on iOS.
- New Radar protocol messages.

## Checks

- RadarKitTests pass, including the new tests for previews and tracking.
- macOS and iOS builds have no new warnings.
- Manual run on Mac and iPhone, with public-domain books only:
  - light and dark appearance;
  - the sidebar cannot be collapsed;
  - previews appear when nearby and stay while away;
  - minutes and pages grow while reading and stop after 5 idle minutes.
