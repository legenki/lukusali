# Pages: cleanup and zoom

Date: 2026-12-21. Status: approved design, not yet implemented.

## Goal

Old scanned books look yellow and grey, and a detail on a scanned page is hard to look at closely. After this change the reader can whiten the paper or turn a scan into clean black and white while it draws each page, without touching the file. On iPhone and iPad a page can be pinched to zoom where the fingers are, moved anywhere with a finger, and stays sharp when zoomed.

### In scope

- Page cleanup for DjVu, comics (CBZ/CBR) and PDF, on every platform.
- Zoom and pan for DjVu and comic pages on iPhone and iPad; zoom fixes for PDF on iPhone and iPad.

### Out of scope

- Zoom changes on Mac (trackpad pinch can come later).
- EPUB, FB2, MOBI and the other text formats: they have no page images.
- Saving a cleaned copy of a file. Nothing is ever written to the book file or next to it.
- Hand-tuned controls (separate brightness, contrast, warmth sliders).

## Page cleanup

### Modes

| Mode | Effect |
|---|---|
| Off | The page as decoded. |
| Whiten Paper | The page's paper colour becomes white; ink gets slightly deeper. Colour illustrations keep their colour. |
| Black & White Scan | The page becomes greyscale; the paper becomes white, grey background and stains disappear, ink becomes black. |

A Strength control (0–100 %, default 80 %) blends the cleaned page with the original.

### How it works

- `PageCleanup` is a small type with no UI. Given a page image it:
  1. Estimates the paper colour from a downscaled copy of the page: per channel (R, G, B), a bright percentile of the pixel values, so that ink and pictures do not count. Pages that are mostly picture still give a sensible estimate because the brightest pixels are paper margins.
  2. Builds a Core Image chain for the mode. Whiten Paper: a colour matrix that maps the paper colour to white and pulls the black point down slightly. Black & White Scan: desaturate, then levels that map the paper's luminance to white and the ink to black.
  3. Blends the result with the original by Strength.
- When the paper is already close to white, the gains are close to 1 and the page barely changes.
- The paper-colour estimate and the per-channel gains are pure functions over pixel values, tested in the non-hosted `RadarKitTests` bundle (the same way as `LibraryShelf`). The Core Image chain is checked in the app.
- One shared `CIContext` (Metal-backed) does the work off the main thread.

### Where it applies

- **DjVu and comics:** `ComicReaderController.image(at:)` runs the cleanup on the decoded `CGImage` in the same background task. The cache holds cleaned pages. Changing the mode or Strength empties the cache and redraws the visible pages.
- **PDF:** the document uses a `PDFPage` subclass (through `PDFDocumentDelegate.classForPage()`). When cleanup is on, the page draws itself into an image, runs the cleanup, and draws that image; text selection, search, highlights and links still come from the real page. Cleaned page images are cached per page and scale so scrolling stays smooth. When cleanup is off, the page draws as it does today.
- **Dark themes:** cleanup comes first, then the existing "Apply theme to pages" inversion, so a dark theme shows clean black pages instead of brown ones.

### Settings

- The Appearance sheet gets a "Pages" section, shown only for PDF, DjVu and comics: a picker (Off / Whiten Paper / Black & White Scan) and a Strength slider, disabled when the mode is Off.
- The choice is stored per book: `Book` gets two optional properties, `pageCleanupRaw: String?` and `pageCleanupStrength: Double?`. SwiftData adds optional properties without a risky migration.
- A book with no stored choice uses the last values chosen in any book, kept in `ReaderSettings` (`pageCleanup`, `pageCleanupStrength`), which decode tolerantly so old stored settings still load. Defaults: Off, 80 %.

## Zoom and pan (iPhone and iPad)

### DjVu and comics

Each page sits in its own zoomable area built on `UIScrollView`, the same model as the Photos app:

- Pinch zooms around the point between the fingers, from 1× (whole page) to 5×.
- A zoomed page moves with one finger in any direction, with bouncing edges.
- Double tap zooms to 2.5× around the tapped point; double tap on a zoomed page returns to the whole page.
- While a page is zoomed, a swipe moves the page instead of turning it. Turning pages works again once the page is back at 1×, or when the zoomed page is already at its edge in the swipe direction. Tap zones that turn pages are ignored while the page is zoomed; a single tap still shows and hides the reader controls.
- Turning to another page shows it whole; a page scrolled away resets to 1×.
- **Sharpness:** pages are decoded at about 2600 px. When a pinch ends above 1.5×, a DjVu page is rendered again at the size it is shown (capped at about 6000 px on the long side) and swapped in without moving the view; page cleanup applies to it too. Comic images stay at the file's own resolution.

### PDF

- `applySettings` no longer resets the zoom: `autoScales` is set when the document opens and when the page layout changes, not on every settings change.
- Maximum zoom is 5× the fit-to-width scale.
- Double tap zooms in around the tapped point; double tap on a zoomed page returns to fit.
- Text selection and links keep working.

### Mac

Unchanged.

## Errors and limits

- If Core Image fails on a page, that page is shown uncleaned. Nothing is reported to the person.
- If the sharper DjVu render fails or is cancelled (the page was turned), the decoded page stays.
- Cleanup and sharper renders run off the main thread and are cancelled when their page leaves the screen, as decoding is today.

## Testing

- RadarKitTests (not hosted): paper-colour estimate (white page, yellow page, page with dark ink, page that is mostly a picture with white margins), gains clamped for an already-white page, Strength blending at 0, 50 and 100 %.
- Build iOS and macOS with no errors and no new Swift 6 warnings. The macOS build gets `DEVELOPMENT_TEAM` on the command line; it is never committed.
- Do not run hosted app tests and do not add any.
- Manual check on iPhone, iPad and Mac only when the person asks for the app to be run, with public-domain scans only: each mode and Strength on a DjVu, a comic and a scanned PDF; a dark theme with cleanup; pinch, pan, double tap and page turning while zoomed on DjVu and comics; sharpness after zooming a DjVu page; PDF zoom kept after changing a setting; text selection in a zoomed PDF.
