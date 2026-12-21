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
    /// Progress covered by counted page steps since the last flush; jumps and backward moves are left out.
    private var coveredProgress: Double = 0
    private var pages = 0
    private var lastPageAt = Date.distantPast
    private var idleTimer: Timer?
    /// False while the scene is not in the foreground: nothing is counted, even if pages change.
    private var isActive = true
    /// The first position change after opening (the restore) only sets the baseline.
    /// `lastProgress` stays current while paused, so the baseline survives a pause.
    private var hasBaseline = false

    init(book: Book, progress: Double, isScrollMode: Bool) {
        self.book = book
        self.isScrollMode = isScrollMode
        self.lastProgress = progress
    }

    /// Any reader input: a page turn, scroll, tap or key. Starts or extends counting.
    func input() {
        guard isActive else { return }
        lastInput = .now
        if spanStart == nil { spanStart = .now }
        scheduleIdleCheck()
    }

    func progressChanged(to progress: Double) {
        defer { lastProgress = progress }
        guard isActive else { return }
        guard hasBaseline else { hasBaseline = true; return }
        guard ReadingMath.isPageStep(from: lastProgress, to: progress) else { return }
        coveredProgress += progress - lastProgress
        // In scroll mode a page is a burst of small moves; merge moves closer than 2 seconds.
        if isScrollMode && Date.now.timeIntervalSince(lastPageAt) < 2 { lastPageAt = .now; return }
        lastPageAt = .now
        pages += 1
        input()
    }

    /// The scene left the foreground or the reader is closing: save, then count nothing until resumed.
    func pause() {
        flush()
        isActive = false
    }

    /// The scene is back: start a fresh span; time from before the pause was already saved.
    func resume() {
        isActive = true
        spanStart = nil
        input()
    }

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
            LibraryStore.shared.addReadingSpeed(book, seconds: counted, progress: coveredProgress)
        }
        spanStart = nil
        pages = 0
        coveredProgress = 0
    }

    private func scheduleIdleCheck() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: ReadingMath.idleCutoff, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
    }
}
