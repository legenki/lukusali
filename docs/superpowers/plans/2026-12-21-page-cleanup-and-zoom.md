# Page Cleanup and Zoom Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Scanned pages (DjVu, comics, PDF) can be whitened or turned into clean black and white while they are drawn, without touching the file; on iPhone and iPad pages zoom where the fingers pinch, pan anywhere, and stay sharp.

**Architecture:** Pure arithmetic (`PageCleanupMath`) estimates the paper colour and builds per-channel transforms; it is compiled into the non-hosted `RadarKitTests` bundle and tested there. `PageCleaner` applies the transform with Core Image. The comic/DjVu controller cleans pages after decoding; PDF uses a `PDFPage` subclass that draws a cleaned bitmap of itself. Settings live per book on `Book`, with the last choice in `ReaderSettings`. Zoom for DjVu and comics uses a `UIScrollView` per page; PDF zoom adjusts the existing `PDFView`.

**Tech Stack:** Swift 6, SwiftUI, UIKit (iOS zoom), PDFKit, Core Image, SwiftData, XcodeGen, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-21-page-cleanup-and-zoom-design.md`

## Global Constraints

- The app module defaults to MainActor isolation; `RadarKitTests` defaults to nonisolated. Code compiled into both must be marked `nonisolated`. Code that PDFKit calls on its drawing threads must be `nonisolated` and thread-safe.
- Build iOS and macOS with no errors and no new Swift 6 warnings.
- The macOS build needs a development team, passed only on the command line and never committed: `T=$(cat /private/tmp/claude-501/s/502102471339/scratchpad/team)`, then `DEVELOPMENT_TEAM="$T" -allowProvisioningUpdates`.
- Run only the RadarKit tests (not hosted). Do not run hosted app tests and do not add any. Never launch the app (not on Mac, not on a simulator, not on a device).
- Nothing is ever written to a book file or next to it.
- Modes: Off, Whiten Paper, Black & White Scan. Strength 0–100 %, default 80 %. Defaults: Off, 80 %.
- Per-book storage: `Book.pageCleanupRaw: String?`, `Book.pageCleanupStrength: Double?`. Last choice: `ReaderSettings.pageCleanup`.
- Zoom (iPhone and iPad only): 1×–5×; double tap 2.5× around the tapped point, again returns to whole page; sharper DjVu render above 1.5×, capped at about 6000 px on the long side. Mac zoom is unchanged.
- Copyrighted books the person owns are never shown or published.

Commands used below:

```bash
# Tests (RadarKitTests only)
cd /Users/andy/Documents/GitHub/lukusali && T=$(cat /private/tmp/claude-501/s/502102471339/scratchpad/team) && xcodegen -q && xcodebuild test -project Lukusali.xcodeproj -scheme Lukusali-macOS -destination 'platform=macOS' -only-testing:RadarKitTests DEVELOPMENT_TEAM="$T" -allowProvisioningUpdates 2>&1 | grep -E "error:|warning:.*Lukusali/|Test run with|TEST (SUCCEEDED|FAILED)" | tail -40
```

```bash
# Builds
cd /Users/andy/Documents/GitHub/lukusali && T=$(cat /private/tmp/claude-501/s/502102471339/scratchpad/team) && xcodegen -q && xcodebuild build -project Lukusali.xcodeproj -scheme Lukusali-macOS -destination 'platform=macOS' DEVELOPMENT_TEAM="$T" -allowProvisioningUpdates 2>&1 | grep -E "error:|warning:.*Lukusali/" ; echo "mac exit ${pipestatus[1]}" && xcodebuild build -project Lukusali.xcodeproj -scheme Lukusali-iOS -destination 'generic/platform=iOS Simulator' 2>&1 | grep -E "error:|warning:.*Lukusali/" ; echo "ios exit ${pipestatus[1]}"
```

Builds pass when each prints `exit 0` and no `error:` lines; compare `warning:` lines with the same command on the commit before the task — no new ones. Before running `xcodegen` with a new source file listed in `project.yml`, the file must exist.

---

### Task 1: `PageCleanupMath` (paper colour and transforms)

**Files:**
- Create: `Lukusali/Reader/PageCleanupMath.swift`
- Create: `Tests/RadarKitTests/PageCleanupMathTests.swift`
- Modify: `project.yml` (RadarKitTests sources)

**Interfaces:**
- Produces: `nonisolated enum PageCleanupMode: String, Codable, CaseIterable, Identifiable, Sendable { case off, whitenPaper, blackAndWhite }`; `nonisolated struct PageCleanupSettings: Codable, Hashable, Sendable { var mode; var strength; static let off; var isActive }`; `nonisolated enum PageCleanupMath` with `percentile(_:fraction:)`, `paperColor(rgba:)`, `whiteningGains(paper:)`, `luminance(_:)`, `scaledGains(_:strength:)`, `channelTransform(gain:blackPoint:)`, `blackPoint(for:strength:)`.

- [ ] **Step 1: List the file for the test bundle**

In `project.yml`, add to the `RadarKitTests` sources, after the `LibraryShelf.swift` entry:

```yaml
      - path: Lukusali/Reader/PageCleanupMath.swift
```

- [ ] **Step 2: Write the failing tests**

Create `Tests/RadarKitTests/PageCleanupMathTests.swift`:

```swift
import Foundation
import Testing

/// An RGBA8 bitmap with `count` pixels of each colour, in order.
private func bitmap(_ parts: [(count: Int, rgb: (UInt8, UInt8, UInt8))]) -> [UInt8] {
    parts.flatMap { part in (0..<part.count).flatMap { _ in [part.rgb.0, part.rgb.1, part.rgb.2, 255] } }
}

private func close(_ a: Double, _ b: Double, _ tolerance: Double = 0.01) -> Bool { abs(a - b) <= tolerance }

@Suite struct PageCleanupMathTests {
    @Test func whitePageHasWhitePaperAndNoGain() {
        let paper = PageCleanupMath.paperColor(rgba: bitmap([(900, (255, 255, 255)), (100, (20, 20, 20))]))
        #expect(close(paper.x, 1) && close(paper.y, 1) && close(paper.z, 1))
        let gains = PageCleanupMath.whiteningGains(paper: paper)
        #expect(close(gains.x, 1) && close(gains.y, 1) && close(gains.z, 1))
    }

    @Test func yellowPageGivesItsPaperColour() {
        let paper = PageCleanupMath.paperColor(rgba: bitmap([(850, (250, 235, 190)), (150, (40, 35, 30))]))
        #expect(close(paper.x, 250 / 255) && close(paper.y, 235 / 255) && close(paper.z, 190 / 255))
        let gains = PageCleanupMath.whiteningGains(paper: paper)
        #expect(close(gains.z, 255 / 190))
    }

    @Test func pictureWithWhiteMarginsStillFindsThePaper() {
        let paper = PageCleanupMath.paperColor(rgba: bitmap([(800, (60, 70, 80)), (200, (245, 240, 220))]))
        #expect(close(paper.x, 245 / 255) && close(paper.z, 220 / 255))
    }

    @Test func darkPaperGainIsCapped() {
        let gains = PageCleanupMath.whiteningGains(paper: SIMD3(0.1, 0.2, 0.9))
        #expect(close(gains.x, 1 / PageCleanupMath.darkestPaper) && close(gains.y, 1 / PageCleanupMath.darkestPaper))
        #expect(close(gains.z, 1 / 0.9))
    }

    @Test func strengthScalesTheGains() {
        let gains = SIMD3(2.0, 1.5, 1.0)
        #expect(PageCleanupMath.scaledGains(gains, strength: 0) == SIMD3(1, 1, 1))
        #expect(PageCleanupMath.scaledGains(gains, strength: 0.5) == SIMD3(1.5, 1.25, 1))
        #expect(PageCleanupMath.scaledGains(gains, strength: 1) == gains)
    }

    @Test func channelTransformMapsPaperToWhiteAndBlackPointToBlack() {
        let t = PageCleanupMath.channelTransform(gain: 1.25, blackPoint: 0.1)
        #expect(close(0.8 * t.scale + t.bias, 1))      // paper 0.8 becomes white
        #expect(close(0.08 * t.scale + t.bias, 0))     // 0.1 after the gain becomes black
        let none = PageCleanupMath.channelTransform(gain: 1, blackPoint: 0)
        #expect(none.scale == 1 && none.bias == 0)
    }

    @Test func blackPointGrowsWithStrengthAndIsZeroWhenOff() {
        #expect(PageCleanupMath.blackPoint(for: .off, strength: 1) == 0)
        #expect(PageCleanupMath.blackPoint(for: .whitenPaper, strength: 0) == 0)
        #expect(PageCleanupMath.blackPoint(for: .blackAndWhite, strength: 1) > PageCleanupMath.blackPoint(for: .whitenPaper, strength: 1))
    }

    @Test func settingsAreActiveOnlyWithAModeAndStrength() {
        #expect(!PageCleanupSettings.off.isActive)
        #expect(!PageCleanupSettings(mode: .whitenPaper, strength: 0).isActive)
        #expect(PageCleanupSettings(mode: .blackAndWhite, strength: 0.8).isActive)
        #expect(PageCleanupSettings().strength == 0.8)
    }
}
```

- [ ] **Step 3: Create a stub so XcodeGen accepts the listed file, run the tests, see them fail**

Create `Lukusali/Reader/PageCleanupMath.swift` containing only `import Foundation`. Run the test command. Expected: build errors such as `cannot find 'PageCleanupMath' in scope`.

- [ ] **Step 4: Write `PageCleanupMath`**

Replace `Lukusali/Reader/PageCleanupMath.swift` with:

```swift
import Foundation

/// How the reader cleans scanned pages while drawing them.
nonisolated enum PageCleanupMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case off, whitenPaper, blackAndWhite
    var id: String { rawValue }
}

nonisolated struct PageCleanupSettings: Codable, Hashable, Sendable {
    var mode: PageCleanupMode = .off
    /// 0...1; how far the page moves from the original towards the cleaned page.
    var strength: Double = 0.8

    static let off = PageCleanupSettings()
    var isActive: Bool { mode != .off && strength > 0 }
}

/// The arithmetic behind page cleanup, kept apart from Core Image so it can be tested.
nonisolated enum PageCleanupMath {
    /// The paper is the colour this fraction of pixels is darker than; ink and pictures fall below it.
    static let paperPercentile = 0.95
    /// Paper darker than this is treated as this, so dark pages are not blown out.
    static let darkestPaper = 0.35
    /// Black point at full strength, per mode: values below it become black.
    static let fullBlackPoint: [PageCleanupMode: Double] = [.off: 0, .whitenPaper: 0.06, .blackAndWhite: 0.18]

    /// The value (0...1) below which `fraction` of a channel's 256-bin histogram lies.
    static func percentile(_ histogram: [Int], fraction: Double) -> Double {
        let total = histogram.reduce(0, +)
        guard total > 0 else { return 1 }
        let target = max(1, Int((Double(total) * fraction).rounded(.up)))
        var seen = 0
        for (value, count) in histogram.enumerated() {
            seen += count
            if seen >= target { return Double(value) / 255 }
        }
        return 1
    }

    /// The paper colour of an RGBA8 bitmap: a bright percentile of each channel.
    static func paperColor(rgba: [UInt8]) -> SIMD3<Double> {
        var r = [Int](repeating: 0, count: 256), g = r, b = r
        var i = 0
        while i + 3 < rgba.count {
            r[Int(rgba[i])] += 1
            g[Int(rgba[i + 1])] += 1
            b[Int(rgba[i + 2])] += 1
            i += 4
        }
        return SIMD3(percentile(r, fraction: paperPercentile),
                     percentile(g, fraction: paperPercentile),
                     percentile(b, fraction: paperPercentile))
    }

    /// Per-channel gains that map `paper` to white: 1 for white paper, at most `1 / darkestPaper`.
    static func whiteningGains(paper: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(1 / max(paper.x, darkestPaper), 1 / max(paper.y, darkestPaper), 1 / max(paper.z, darkestPaper))
    }

    /// Rec. 709 luminance of a colour.
    static func luminance(_ c: SIMD3<Double>) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }

    /// Gains moved from 1 towards `gains` by `strength` (0...1).
    static func scaledGains(_ gains: SIMD3<Double>, strength: Double) -> SIMD3<Double> {
        let s = min(max(strength, 0), 1)
        return SIMD3(repeating: 1) + (gains - SIMD3(repeating: 1)) * s
    }

    /// The black point for a mode at a strength.
    static func blackPoint(for mode: PageCleanupMode, strength: Double) -> Double {
        (fullBlackPoint[mode] ?? 0) * min(max(strength, 0), 1)
    }

    /// `out = in * scale + bias`: applies `gain`, then stretches so `blackPoint` becomes 0 and 1 stays 1.
    static func channelTransform(gain: Double, blackPoint: Double) -> (scale: Double, bias: Double) {
        let bp = min(max(blackPoint, 0), 0.9)
        return (gain / (1 - bp), -bp / (1 - bp))
    }
}
```

- [ ] **Step 5: Run the tests and see them pass**

Run the test command. Expected: `Test run with 65 tests in 8 suites passed`.

- [ ] **Step 6: Build both apps** (build command; `mac exit 0`, `ios exit 0`).

- [ ] **Step 7: Commit**

```bash
git add project.yml Lukusali.xcodeproj/project.pbxproj Lukusali/Reader/PageCleanupMath.swift Tests/RadarKitTests/PageCleanupMathTests.swift
git commit -m "Add the page cleanup arithmetic" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: Clean DjVu and comic pages; the Pages settings

**Files:**
- Create: `Lukusali/Reader/PageCleaner.swift`
- Modify: `Lukusali/Models/ReaderSettings.swift`, `Lukusali/Models/Models.swift`, `Lukusali/Reader/ReaderEngine.swift`, `Lukusali/Reader/ComicReader.swift`, `Lukusali/Reader/ReaderView.swift`, `Lukusali/Reader/ReaderSheets.swift`

**Interfaces:**
- Consumes: Task 1 types.
- Produces: `nonisolated enum PageCleaner { static func clean(_ image: CGImage, _ settings: PageCleanupSettings) -> CGImage }`; `protocol PageCleanupTarget: AnyObject { func applyPageCleanup(_ settings: PageCleanupSettings) }`; `Book.pageCleanup: PageCleanupSettings?`; `ReaderSettings.pageCleanup`; `ComicReaderController.renderGeneration: Int`; `AppearanceSheet(isPDF:isComic:book:)`. Task 3 makes `PDFReaderController` a `PageCleanupTarget`.

- [ ] **Step 1: `PageCleaner`**

Create `Lukusali/Reader/PageCleaner.swift`:

```swift
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins

/// Cleans page images with Core Image. Safe to call from any thread.
nonisolated enum PageCleaner {
    /// No working colour space: the matrix works on the image's own encoded values, which the paper estimate measured.
    private static let context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])

    /// The cleaned page, or the page itself when cleanup is off or Core Image fails.
    static func clean(_ image: CGImage, _ settings: PageCleanupSettings) -> CGImage {
        guard settings.isActive, let paper = paperColor(of: image) else { return image }
        var input = CIImage(cgImage: image)
        var gains = PageCleanupMath.whiteningGains(paper: paper)
        if settings.mode == .blackAndWhite {
            let mono = CIFilter.colorControls()
            mono.inputImage = input
            mono.saturation = 0
            guard let gray = mono.outputImage else { return image }
            input = gray
            gains = SIMD3(repeating: 1 / max(PageCleanupMath.luminance(paper), PageCleanupMath.darkestPaper))
        }
        let scaled = PageCleanupMath.scaledGains(gains, strength: settings.strength)
        let bp = PageCleanupMath.blackPoint(for: settings.mode, strength: settings.strength)
        let r = PageCleanupMath.channelTransform(gain: scaled.x, blackPoint: bp)
        let g = PageCleanupMath.channelTransform(gain: scaled.y, blackPoint: bp)
        let b = PageCleanupMath.channelTransform(gain: scaled.z, blackPoint: bp)
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = input
        matrix.rVector = CIVector(x: r.scale, y: 0, z: 0, w: 0)
        matrix.gVector = CIVector(x: 0, y: g.scale, z: 0, w: 0)
        matrix.bVector = CIVector(x: 0, y: 0, z: b.scale, w: 0)
        matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        matrix.biasVector = CIVector(x: r.bias, y: g.bias, z: b.bias, w: 0)
        let space = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let out = matrix.outputImage?.cropped(to: input.extent),
              let cleaned = context.createCGImage(out, from: out.extent, format: .RGBA8, colorSpace: space) else { return image }
        return cleaned
    }

    /// Draws a small copy of the page and estimates its paper colour.
    static func paperColor(of image: CGImage) -> SIMD3<Double>? {
        let side = 96
        let landscape = image.width >= image.height
        let w = landscape ? side : max(1, side * image.width / max(1, image.height))
        let h = landscape ? max(1, side * image.height / max(1, image.width)) : side
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? PageCleanupMath.paperColor(rgba: pixels) : nil
    }
}
```

If `image.colorSpace` is not RGB (a grayscale CGImage), `CGContext` creation fails; in `paperColor(of:)` fall back to `CGColorSpaceCreateDeviceRGB()` when `image.colorSpace?.model != .rgb`, and in `clean` use device RGB for the output space in that case.

- [ ] **Step 2: Store the choice per book and as the last choice**

In `Lukusali/Models/ReaderSettings.swift`, inside `ReaderSettings`, after `var comicRTL = false`, add:

```swift
    // Scanned pages
    /// The last page cleanup chosen in any book; books without their own choice start with it.
    var pageCleanup = PageCleanupSettings()
```

and in `init(from:)`, after the `comicRTL = d(.comicRTL, comicRTL);` statement, add `pageCleanup = d(.pageCleanup, pageCleanup)`.

In `Lukusali/Models/Models.swift`, in `Book`, after `var contentHash: String?`, add:

```swift
    /// This book's page cleanup (`PageCleanupMode` raw value) and strength; nil until chosen.
    var pageCleanupRaw: String?
    var pageCleanupStrength: Double?
```

and after the `Book` class add:

```swift
extension Book {
    /// The book's own page cleanup, or nil when none was chosen for it.
    var pageCleanup: PageCleanupSettings? {
        get {
            guard let mode = pageCleanupRaw.flatMap(PageCleanupMode.init(rawValue:)) else { return nil }
            return PageCleanupSettings(mode: mode, strength: pageCleanupStrength ?? PageCleanupSettings().strength)
        }
        set {
            pageCleanupRaw = newValue?.mode.rawValue
            pageCleanupStrength = newValue?.strength
        }
    }
}
```

- [ ] **Step 3: The target protocol**

In `Lukusali/Reader/ReaderEngine.swift`, after `protocol ReaderEngine`, add:

```swift
/// An engine that draws page images and can clean them.
protocol PageCleanupTarget: AnyObject {
    func applyPageCleanup(_ settings: PageCleanupSettings)
}
```

- [ ] **Step 4: Clean comic and DjVu pages**

In `Lukusali/Reader/ComicReader.swift`:

Make `ComicReaderController` conform: `final class ComicReaderController: ReaderEngine, PageCleanupTarget {`. Add properties:

```swift
    /// Bumped when page cleanup changes, so visible pages load again.
    var renderGeneration = 0
    @ObservationIgnored private(set) var cleanup = PageCleanupSettings.off
```

Add:

```swift
    func applyPageCleanup(_ settings: PageCleanupSettings) {
        guard settings != cleanup else { return }
        cleanup = settings
        cache.removeAllObjects()
        renderGeneration += 1
    }
```

In `image(at:maxPixel:)`, replace the detached task and caching with:

```swift
        let source = book.source
        let settings = cleanup
        let img = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            source.image(at: index, maxPixel: maxPixel).map { PageCleaner.clean($0, settings) }
        }.value
        // A page cleaned with settings that changed meanwhile is shown but not kept.
        if let img, settings == cleanup { cache.setObject(ImageBox(img), forKey: NSNumber(value: index)) }
        return img
```

In `ComicPage`, add `@State private var loadedGeneration = -1` and replace the `.task(id:)` modifier with:

```swift
        .task(id: PageLoad(near: abs(index - controller.pageIndex) <= 2, generation: controller.renderGeneration)) {
            guard abs(index - controller.pageIndex) <= 2,
                  image == nil || loadedGeneration != controller.renderGeneration else { return }
            let generation = controller.renderGeneration
            // Keep the old page on screen until the new one is ready.
            if let fresh = await controller.image(at: index) {
                image = fresh
                loadedGeneration = generation
            }
        }
```

and add next to `ComicPage`:

```swift
private struct PageLoad: Hashable {
    let near: Bool
    let generation: Int
}
```

- [ ] **Step 5: Apply the book's choice in the reader**

In `Lukusali/Reader/ReaderView.swift`, in `ReaderView`:

Add `@State private var cleanupTask: Task<Void, Never>?` and:

```swift
    /// The book's own page cleanup, or the last one chosen.
    private var pageCleanup: PageCleanupSettings { session.book.pageCleanup ?? s.pageCleanup }
```

After `.onChange(of: settings.reader) { _, new in engine.applySettings(new) }`, add:

```swift
        .onChange(of: pageCleanup) { _, new in
            // A dragged Strength slider changes many times a second; redraw once it settles.
            cleanupTask?.cancel()
            cleanupTask = Task {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                (engine as? PageCleanupTarget)?.applyPageCleanup(new)
            }
        }
```

In `begin()`, before `engine.refreshHighlights(...)`, add `(engine as? PageCleanupTarget)?.applyPageCleanup(pageCleanup)`.

Change `AppearanceSheet(isPDF: isPDF, isComic: isComic)` to `AppearanceSheet(isPDF: isPDF, isComic: isComic, book: session.book)`.

- [ ] **Step 6: The Pages section**

In `Lukusali/Reader/ReaderSheets.swift`, in `AppearanceSheet`, add `let book: Book` after `let isComic: Bool`. After the `if isComic { Section("Comics") … }` block, add:

```swift
                if isPDF || isComic {
                    Section {
                        Picker("Clean Up", selection: cleanup.mode) {
                            Text("Off").tag(PageCleanupMode.off)
                            Text("Whiten Paper").tag(PageCleanupMode.whitenPaper)
                            Text("Black & White Scan").tag(PageCleanupMode.blackAndWhite)
                        }
                        LabeledContent("Strength") { Slider(value: cleanup.strength, in: 0...1) }
                            .disabled(cleanup.wrappedValue.mode == .off)
                    } header: {
                        Text("Pages")
                    } footer: {
                        Text("Whitens yellowed paper in scans while they are shown. The file is not changed.")
                    }
                }
```

and add to `AppearanceSheet`:

```swift
    /// This book's page cleanup; choosing one also makes it the default for books without their own.
    private var cleanup: Binding<PageCleanupSettings> {
        Binding(get: { book.pageCleanup ?? store.reader.pageCleanup },
                set: { book.pageCleanup = $0; store.reader.pageCleanup = $0 })
    }
```

Check `grep -rn "AppearanceSheet(" Lukusali` — every call passes `book:`.

- [ ] **Step 7: Run the tests and build both apps** (65 tests pass; `mac exit 0`, `ios exit 0`, no new warnings).

- [ ] **Step 8: Commit**

```bash
git add Lukusali
git commit -m "Clean scanned comic and DjVu pages while drawing them" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 3: Clean PDF pages

**Files:**
- Create: `Lukusali/Reader/CleanPDFPage.swift`
- Modify: `Lukusali/Reader/PDFReader.swift`

**Interfaces:**
- Consumes: `PageCleaner.clean`, `PageCleanupSettings`, `PageCleanupTarget` (Task 2).
- Produces: `nonisolated final class PDFCleanupState`, `nonisolated final class CleanPDFPage: PDFPage`; `PDFReaderController: PageCleanupTarget`.

- [ ] **Step 1: The page subclass**

Create `Lukusali/Reader/CleanPDFPage.swift`:

```swift
import PDFKit

/// Page cleanup for one PDF document, read by its pages on PDFKit's drawing threads.
nonisolated final class PDFCleanupState: @unchecked Sendable {
    private let lock = NSLock()
    private var current = PageCleanupSettings.off
    private var version = 0
    /// Cleaned page bitmaps by "page-scale-version". NSCache is thread-safe.
    let images = NSCache<NSString, CGImageBox>()

    init() { images.countLimit = 12 }

    var snapshot: (settings: PageCleanupSettings, version: Int) { lock.withLock { (current, version) } }

    func set(_ settings: PageCleanupSettings) {
        lock.withLock { current = settings; version += 1 }
        images.removeAllObjects()
    }

    private static let registryLock = NSLock()
    nonisolated(unsafe) private static let registry = NSMapTable<PDFDocument, PDFCleanupState>.weakToStrongObjects()

    static func state(for document: PDFDocument) -> PDFCleanupState? { registryLock.withLock { registry.object(forKey: document) } }
    static func register(_ state: PDFCleanupState, for document: PDFDocument) { registryLock.withLock { registry.setObject(state, forKey: document) } }
}

nonisolated final class CGImageBox: @unchecked Sendable {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}

/// A PDF page that, while cleanup is on, draws a cleaned bitmap of itself and then its annotations.
nonisolated final class CleanPDFPage: PDFPage, @unchecked Sendable {
    /// Longest side of a cleaned bitmap, in pixels.
    private static let maxPixels: CGFloat = 4096
    /// One render of this page at a time; tiles of the same page wait and then use the cached bitmap.
    private let renderLock = NSLock()

    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        guard rotation == 0, let document, let state = PDFCleanupState.state(for: document) else {
            return super.draw(with: box, to: context)
        }
        let (settings, version) = state.snapshot
        guard settings.isActive, let image = cleanedImage(box: box, scale: Self.scale(of: context), settings: settings,
                                                         version: version, state: state, document: document) else {
            return super.draw(with: box, to: context)
        }
        let bounds = self.bounds(for: box)
        context.saveGState()
        context.interpolationQuality = .high
        context.draw(image, in: bounds)
        context.restoreGState()
        for annotation in annotations where annotation.shouldDisplay {
            annotation.draw(with: box, in: context)
        }
    }

    /// Pixels per page point in this context, rounded up to a power of two so zooming reuses bitmaps.
    private static func scale(of context: CGContext) -> CGFloat {
        let t = context.ctm
        let raw = max(hypot(t.a, t.b), 0.25)
        return pow(2, ceil(log2(raw)))
    }

    private func cleanedImage(box: PDFDisplayBox, scale: CGFloat, settings: PageCleanupSettings, version: Int,
                              state: PDFCleanupState, document: PDFDocument) -> CGImage? {
        let bounds = self.bounds(for: box)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let s = min(scale, Self.maxPixels / max(bounds.width, bounds.height))
        let key = "\(document.index(for: self))-\(box.rawValue)-\(s)-\(version)" as NSString
        if let hit = state.images.object(forKey: key) { return hit.image }
        return renderLock.withLock { () -> CGImage? in
            if let hit = state.images.object(forKey: key) { return hit.image }
            let w = Int((bounds.width * s).rounded(.up)), h = Int((bounds.height * s).rounded(.up))
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.scaleBy(x: s, y: s)
            ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
            // Annotations are drawn on top uncleaned, so highlight colours keep their colour.
            let showed = displaysAnnotations
            displaysAnnotations = false
            super.draw(with: box, to: ctx)
            displaysAnnotations = showed
            guard let raw = ctx.makeImage() else { return nil }
            let cleaned = PageCleaner.clean(raw, settings)
            state.images.setObject(CGImageBox(cleaned), forKey: key)
            return cleaned
        }
    }
}
```

`CGImageBox` may clash with an existing type name; check with `grep -rn "class CGImageBox\|struct CGImageBox" Lukusali` and rename to `CleanedImageBox` if needed.

- [ ] **Step 2: Use it in the PDF reader**

In `Lukusali/Reader/PDFReader.swift`:

- Make the controller conform: `final class PDFReaderController: NSObject, ReaderEngine, PageCleanupTarget, PDFDocumentDelegate {` (keep any existing conformances).
- Add `@ObservationIgnored private let cleanupState = PDFCleanupState()`.
- `classForPage` must be answered before PDFKit creates any page object, so set the document's delegate before anything touches pages. `PDFDocument`'s delegate is weak and the controller is created after the outline walk; therefore create a small delegate object first:

```swift
/// Tells PDFKit to make every page a `CleanPDFPage`. Set before any page is read.
nonisolated final class CleanPageFactory: NSObject, PDFDocumentDelegate, @unchecked Sendable {
    static let shared = CleanPageFactory()
    func classForPage() -> AnyClass { CleanPDFPage.self }
}
```

  In `init?(url:)`, right after `guard let doc = PDFDocument(url: url) else { return nil }`, add `doc.delegate = CleanPageFactory.shared`. After `super.init()`, add `PDFCleanupState.register(cleanupState, for: doc)`. (Do not add `PDFDocumentDelegate` to the controller then; the factory is the delegate.)
- Add:

```swift
    func applyPageCleanup(_ settings: PageCleanupSettings) {
        guard settings != cleanupState.snapshot.settings else { return }
        cleanupState.set(settings)
        // Ask PDFView to draw every page again.
        for i in 0..<document.pageCount {
            if let page = document.page(at: i) { pdfView.annotationsChanged(on: page) }
        }
    }
```

- [ ] **Step 3: Check the page class is used**

Add a debug-only assertion in `init?(url:)` after setting the delegate and reading the first page: `assert(doc.pageCount == 0 || doc.page(at: 0) is CleanPDFPage, "PDF pages must be CleanPDFPage")`. If it does not hold (PDFKit created pages before the delegate was set), move the delegate assignment or recreate the document with `PDFDocument(url:)` after setting a delegate on a fresh instance, and explain in the report. Do not launch the app to check: reason from the code and PDFKit's documented behaviour, and state the residual risk in the report.

- [ ] **Step 4: Run the tests and build both apps** (65 tests pass; `mac exit 0`, `ios exit 0`, no new warnings).

- [ ] **Step 5: Commit**

```bash
git add Lukusali
git commit -m "Clean scanned PDF pages while drawing them" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 4: Zoom and pan DjVu and comic pages on iPhone and iPad

**Files:**
- Create: `Lukusali/Reader/ZoomablePage.swift` (iOS only, `#if os(iOS)`)
- Modify: `Lukusali/Reader/ComicReader.swift`

**Interfaces:**
- Consumes: `ComicReaderController` (`image(at:)`, `cleanup`, `renderGeneration`, `book.source`).
- Produces: `ComicReaderController.isPageZoomed: Bool`; `ComicReaderController.sharperImage(at:longSide:) async -> CGImage?`; `ZoomablePageView`.

- [ ] **Step 1: The zoomable view**

Create `Lukusali/Reader/ZoomablePage.swift`:

```swift
#if os(iOS)
import SwiftUI
import UIKit

/// One page image that zooms where the fingers pinch (1×–5×), pans anywhere when zoomed,
/// and zooms to 2.5× around a double tap. Taps report a point normalized to the page frame.
struct ZoomablePageView: UIViewRepresentable {
    let image: CGImage
    /// Pages scrolled away return to the whole page.
    let isCurrent: Bool
    var onTap: (CGPoint) -> Void
    var onZoomChange: (CGFloat) -> Void
    /// The zoom scale and the view's long side in pixels, when a pinch or double tap ends.
    var onZoomEnd: (CGFloat, CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PageScrollView {
        let view = PageScrollView()
        view.delegate = context.coordinator
        let double = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        double.numberOfTapsRequired = 2
        view.addGestureRecognizer(double)
        let single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.singleTap(_:)))
        single.require(toFail: double)
        view.addGestureRecognizer(single)
        view.setImage(image)
        return view
    }

    func updateUIView(_ view: PageScrollView, context: Context) {
        context.coordinator.parent = self
        view.setImage(image)
        if !isCurrent && view.zoomScale != 1 { view.setZoomScale(1, animated: false) }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: ZoomablePageView
        init(_ parent: ZoomablePageView) { self.parent = parent }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { (scrollView as? PageScrollView)?.imageView }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView as? PageScrollView)?.centerContent()
            parent.onZoomChange(scrollView.zoomScale)
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            let longSide = max(scrollView.bounds.width, scrollView.bounds.height) * scrollView.traitCollection.displayScale
            parent.onZoomEnd(scale, longSide)
        }

        @objc func singleTap(_ g: UITapGestureRecognizer) {
            guard let view = g.view as? UIScrollView else { return }
            let p = g.location(in: view)
            let visible = CGPoint(x: p.x - view.bounds.minX, y: p.y - view.bounds.minY)
            parent.onTap(CGPoint(x: visible.x / max(1, view.bounds.width), y: visible.y / max(1, view.bounds.height)))
        }

        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let view = g.view as? PageScrollView else { return }
            if view.zoomScale > 1.01 {
                view.setZoomScale(1, animated: true)
            } else {
                let p = g.location(in: view.imageView)
                let size = CGSize(width: view.bounds.width / 2.5, height: view.bounds.height / 2.5)
                view.zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), animated: true)
            }
        }
    }
}

/// A scroll view that fits its image, keeps it centered, and lets horizontal swipes through to the
/// page scroller when the page is whole or already at the edge in the swipe direction.
final class PageScrollView: UIScrollView {
    let imageView = UIImageView()
    private var fittedSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        minimumZoomScale = 1
        maximumZoomScale = 5
        bouncesZoom = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Shows `image`. A sharper render of the same page keeps the current zoom and position.
    func setImage(_ image: CGImage) {
        guard imageView.image?.cgImage !== image else { return }
        let old = imageView.image?.size
        imageView.image = UIImage(cgImage: image)
        let new = imageView.image?.size ?? .zero
        let sameShape = old.map { abs($0.width / max(1, $0.height) - new.width / max(1, new.height)) < 0.01 } ?? false
        if !sameShape { fittedSize = .zero; setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != fittedSize && zoomScale == 1 { fit() }
        centerContent()
    }

    private func fit() {
        guard let size = imageView.image?.size, size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        fittedSize = bounds.size
        let s = min(bounds.width / size.width, bounds.height / size.height)
        imageView.frame = CGRect(x: 0, y: 0, width: size.width * s, height: size.height * s)
        contentSize = imageView.frame.size
    }

    func centerContent() {
        let dx = max(0, (bounds.width - contentSize.width) / 2)
        let dy = max(0, (bounds.height - contentSize.height) / 2)
        contentInset = UIEdgeInsets(top: dy, left: dx, bottom: dy, right: dx)
    }

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g === panGestureRecognizer else { return super.gestureRecognizerShouldBegin(g) }
        if zoomScale <= 1.01 { return false }
        let v = panGestureRecognizer.velocity(in: self)
        guard abs(v.x) > abs(v.y) else { return true }
        let atLeft = contentOffset.x <= -contentInset.left + 1
        let atRight = contentOffset.x >= contentSize.width - bounds.width + contentInset.right - 1
        if (v.x > 0 && atLeft) || (v.x < 0 && atRight) { return false }
        return true
    }
}
#endif
```

- [ ] **Step 2: Sharper renders and the zoomed flag in the controller**

In `ComicReaderController` add:

```swift
    /// Whether the current page is zoomed in (iOS); tap zones don't turn pages then.
    var isPageZoomed = false

    /// The page rendered for a long side of `longSide` pixels (at most 6000), cleaned like the others.
    /// Nil when that is no sharper than the normal decode, or when the page is no longer current.
    func sharperImage(at index: Int, longSide: CGFloat) async -> CGImage? {
        let pixels = Int(min(6000, longSide))
        guard pixels > 2800, index == pageIndex else { return nil }
        let source = book.source
        let settings = cleanup
        let img = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            source.image(at: index, maxPixel: pixels).map { PageCleaner.clean($0, settings) }
        }.value
        return index == pageIndex ? img : nil
    }
```

In `go(to:)` set `isPageZoomed = false`.

- [ ] **Step 3: Use the zoomable view on iOS**

In `ComicReaderView`:

- Wrap the existing `.onTapGesture { location in … }` modifier in `#if os(macOS)` / `#endif` (iOS taps come from the page view).
- Pass the tap handler to the page: `ComicPage(controller: controller, index: i, onTap: pageTap)` and add:

```swift
    /// While the page is zoomed, every tap only shows or hides the controls.
    private func pageTap(_ p: CGPoint) {
        onTap(controller.isPageZoomed ? CGPoint(x: 0.5, y: p.y) : p)
    }
```

In `ComicPage`:

- Add `var onTap: (CGPoint) -> Void`, `@State private var sharp: CGImage?` and `@State private var zoomRequest: ZoomRequest?`.
- Replace the `if let image { … }` branch with:

```swift
            if let image {
                #if os(iOS)
                ZoomablePageView(image: sharp ?? image, isCurrent: index == controller.pageIndex, onTap: onTap,
                                 onZoomChange: { scale in
                                     if index == controller.pageIndex { controller.isPageZoomed = scale > 1.01 }
                                 },
                                 onZoomEnd: { scale, longSide in
                                     zoomRequest = scale > 1.5 ? ZoomRequest(longSide: longSide * scale, generation: controller.renderGeneration) : nil
                                 })
                #else
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(zoom * pinch)
                    .gesture(MagnifyGesture()
                        .updating($pinch) { v, s, _ in s = v.magnification }
                        .onEnded { v in zoom = min(4, max(1, zoom * v.magnification)) })
                    .onTapGesture(count: 2) { withAnimation { zoom = zoom > 1 ? 1 : 2 } }
                #endif
            }
```

  (keep the `else { ProgressView… }` branch).
- Add after the existing `.task(id:)`:

```swift
        .task(id: zoomRequest) {
            guard let request = zoomRequest else { return }
            if let better = await controller.sharperImage(at: index, longSide: request.longSide) { sharp = better }
        }
        .onChange(of: controller.renderGeneration) { _, generation in
            // Cleanup changed: drop the old sharp render and make a new one for the same zoom.
            sharp = nil
            if let r = zoomRequest { zoomRequest = ZoomRequest(longSide: r.longSide, generation: generation) }
        }
        .onChange(of: index == controller.pageIndex) { _, isCurrent in
            if !isCurrent { sharp = nil; zoomRequest = nil }
        }
```

  and next to `PageLoad`:

```swift
private struct ZoomRequest: Hashable {
    let longSide: CGFloat
    let generation: Int
}
```

- [ ] **Step 4: Run the tests and build both apps** (65 tests pass; `mac exit 0`, `ios exit 0`, no new warnings).

- [ ] **Step 5: Commit**

```bash
git add Lukusali
git commit -m "Zoom and pan scanned pages on iPhone and iPad" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 5: PDF zoom on iPhone and iPad

**Files:**
- Modify: `Lukusali/Reader/PDFReader.swift`

**Interfaces:**
- Consumes: the existing `PDFReaderController` (`pdfView`, `applySettings`, `handleTap`, `onTap`).

- [ ] **Step 1: Keep the zoom when settings change**

In `PDFReaderController` add `@ObservationIgnored private var fittedLayout: String?`. In `applySettings(_:)`, replace the final `pdfView.autoScales = true` with:

```swift
        // Fit the page only when the layout changes, so a pinch zoom survives other setting changes.
        let layout = "\(s.pdfLayout.rawValue)-\(s.pdfHorizontal)"
        if layout != fittedLayout {
            fittedLayout = layout
            pdfView.autoScales = true
        }
```

- [ ] **Step 2: Zoom limits follow the fit scale (iOS)**

Add before `PDFReaderController`:

```swift
#if os(iOS)
/// Keeps the zoom range at 1×–5× of the fit scale as the view's size changes.
final class ZoomingPDFView: PDFView {
    override func layoutSubviews() {
        super.layoutSubviews()
        let fit = scaleFactorForSizeToFit
        guard fit > 0 else { return }
        minScaleFactor = fit
        maxScaleFactor = fit * 5
    }
}
#endif
```

In `init?(url:)` replace `pdfView = PDFView()` with:

```swift
        #if os(iOS)
        pdfView = ZoomingPDFView()
        #else
        pdfView = PDFView()
        #endif
```

Add to the controller:

```swift
    /// Whether the page is zoomed in past the fit scale.
    var isZoomed: Bool { pdfView.scaleFactor > pdfView.scaleFactorForSizeToFit * 1.05 }
```

- [ ] **Step 3: Double tap zooms around the tapped point; taps don't turn zoomed pages (iOS)**

In `init?(url:)`, in the `#if os(iOS)` block, after creating `tap`, add:

```swift
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        pdfView.addGestureRecognizer(doubleTap)
        tap.require(toFail: doubleTap)
```

(Create `doubleTap` before `pdfView.addGestureRecognizer(tap)` if the order matters for compilation.) Add:

```swift
    #if os(iOS)
    @objc private func handleDoubleTap(_ g: UITapGestureRecognizer) {
        let fit = pdfView.scaleFactorForSizeToFit
        guard fit > 0 else { return }
        if isZoomed {
            pdfView.autoScales = true
            return
        }
        let p = g.location(in: pdfView)
        guard let page = pdfView.page(for: p, nearest: true) else { return }
        let target = fit * 2.5
        let point = pdfView.convert(p, to: page)
        pdfView.scaleFactor = target
        let size = CGSize(width: pdfView.bounds.width / target, height: pdfView.bounds.height / target)
        pdfView.go(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), on: page)
    }
    #endif
```

In `handleTap(_:)`, change the last line to send the center when zoomed:

```swift
        let n = CGPoint(x: p.x / max(1, pdfView.bounds.width), y: p.y / max(1, pdfView.bounds.height))
        onTap?(isZoomed ? CGPoint(x: 0.5, y: n.y) : n)
```

- [ ] **Step 4: Build both apps and run the tests** (65 tests pass; `mac exit 0`, `ios exit 0`, no new warnings).

- [ ] **Step 5: Commit**

```bash
git add Lukusali
git commit -m "Keep PDF zoom and zoom in with a double tap" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```
