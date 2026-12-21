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
