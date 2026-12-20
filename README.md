<p align="center">
  <img src="docs/icon.png" width="120" alt="Lukusali icon">
</p>

<h1 align="center">Lukusali</h1>

<p align="center">
  A beautiful, native e-book reader for iPhone, iPad and Mac.<br>
  Built with SwiftUI and Liquid Glass. Opens almost every book you own.
</p>

<p align="center">
  <img src="docs/screenshots/library.jpg" width="200" alt="Library">
  <img src="docs/screenshots/reading.jpg" width="200" alt="Reading">
  <img src="docs/screenshots/appearance.jpg" width="200" alt="Appearance settings">
</p>
<p align="center">
  <img src="docs/screenshots/night.jpg" width="200" alt="Night theme">
  <img src="docs/screenshots/search.jpg" width="200" alt="Search in book">
  <img src="docs/screenshots/catalogs.jpg" width="200" alt="OPDS catalogs">
</p>

### iPad

<p align="center">
  <img src="docs/screenshots/ipad/library.jpg" width="420" alt="iPad library with sidebar">
  <img src="docs/screenshots/ipad/reading.jpg" width="420" alt="iPad reading view">
</p>
<p align="center">
  <img src="docs/screenshots/ipad/appearance.jpg" width="420" alt="iPad appearance settings, Night theme">
  <img src="docs/screenshots/ipad/catalogs.jpg" width="420" alt="iPad Project Gutenberg catalog">
</p>

### Mac

<p align="center">
  <img src="docs/screenshots/mac/library.jpg" width="560" alt="Mac library">
  <img src="docs/screenshots/mac/reading.jpg" width="279" alt="Mac reading window">
</p>

## Features

**Formats**
- EPUB, PDF, FB2 / FB2.ZIP, MOBI, AZW3
- DjVu, including text-layer search (powered by DjVuLibre)
- Comics: CBZ, CBR, CB7, CBT
- TXT, RTF, DOCX, HTML

**Library**
- Grid and list views with real covers, authors and series
- Watched folders that are rescanned automatically
- Author and title parsed from file names when a book has no metadata
- Favorites, recent books, authors and formats
- Search by title, author or tag

**Reading**
- Page-turn or scroll modes with smooth animations
- Themes: Day, Paper, Sepia, Dusk, Night, Black and a custom theme, plus a dimming control
- Font, size, line spacing, margins and hyphenation; comfortable line length on wide iPad and Mac windows
- Full-text search with results in context
- Contents, bookmarks, highlights in several colors, underlines and notes
- Dictionary lookup and Wikipedia for selected text
- Hands-free reading: auto-scroll and speed reading (RSVP)
- Read aloud with a choice of voice, a sleep timer, and export of a chapter to audio
- Dedicated readers for PDF and comics/scans

**Catalogs**
- Browse OPDS catalogs: Project Gutenberg and Wikisource come preset
- Add your own catalogs, with logins stored in the Keychain
- Download books straight into the library

**Backup**
- Export and import reading settings

## Requirements

- iOS / iPadOS 26 or later, macOS 26 or later
- Xcode 27 or later to build
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)

## Building

```bash
git clone --recursive https://github.com/legenki/lukusali
cd lukusali
xcodegen generate
open Lukusali.xcodeproj
```

Choose the `Lukusali-iOS` or `Lukusali-macOS` scheme and run.

If you cloned without `--recursive`, fetch DjVuLibre first:

```bash
git submodule update --init
```

## Project layout

| Folder | Contents |
| --- | --- |
| `Lukusali/App` | App entry point and root navigation |
| `Lukusali/Formats` | Parsers for every supported format |
| `Lukusali/Library` | Library store, scanning and views |
| `Lukusali/Reader` | Reader UI, text, PDF and comic engines, speed reading |
| `Lukusali/OPDS` | OPDS catalog client |
| `Lukusali/Services` | Read aloud |
| `Support` | Module maps, Info.plist files and entitlements |
| `Vendor/djvulibre` | DjVuLibre (git submodule) |
| `Promo` | Promo videos and the scripts that build them |

## Promo videos

- [YouTube cut, 40 s, 1080p](Promo/Lukusali-promo-YouTube-1080p.mp4)
- [App Store preview, 29.5 s, 886×1920](Promo/Lukusali-AppPreview-886x1920.mp4)

The books shown in the screenshots and videos are public-domain classics.

## License

Lukusali bundles [DjVuLibre](https://djvu.sourceforge.net), which is licensed under the GNU GPL v2 or later. Builds that include it must be distributed under the GPL.
