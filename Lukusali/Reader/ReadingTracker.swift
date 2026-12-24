import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Counts reading time and pages for the open book while it is on screen.
/// Only one book counts at a time: with several windows open, the one used last.
/// Time stops counting after five idle minutes. It is saved every minute while counting,
/// when counting pauses, when the reader closes and when the app quits.
@MainActor
final class ReadingTracker {
    /// The tracker with an open span; its time is saved before another one starts.
    private static weak var counting: ReadingTracker?

    private let book: Book
    private let isScrollMode: Bool
    /// The largest forward step that counts as a page; larger for paged books of few pages.
    private let maxStep: Double
    private var spanStart: Date?
    private var lastInput = Date.now
    private var lastProgress: Double
    /// Progress covered by counted page steps since the last flush; jumps and backward moves are left out.
    private var coveredProgress: Double = 0
    private var pages = 0
    private var lastPageAt = Date.distantPast
    private var idleTimer: Timer?
    private var checkpointTimer: Timer?
    private var terminationObserver: NSObjectProtocol?
    /// False while the scene is not in the foreground: nothing is counted, even if pages change.
    private var isActive = true
    /// When the reader jumps to a saved position, the first position change (the restore) only
    /// sets the baseline. `lastProgress` stays current while paused, so the baseline survives a pause.
    private var hasBaseline: Bool

    /// - Parameters:
    ///   - pageCount: the page count of a paged book (PDF, comic), or nil for reflowed books.
    ///   - restoring: whether a jump to a saved position is still to come; its change is not counted.
    init(book: Book, progress: Double, isScrollMode: Bool, pageCount: Int?, restoring: Bool) {
        self.book = book
        self.isScrollMode = isScrollMode
        self.maxStep = ReadingMath.maxPageStep(pageCount: pageCount)
        self.lastProgress = progress
        self.hasBaseline = !restoring
        #if os(macOS)
        let terminate = NSApplication.willTerminateNotification
        #else
        let terminate = UIApplication.willTerminateNotification
        #endif
        terminationObserver = NotificationCenter.default.addObserver(forName: terminate, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
    }

    isolated deinit {
        idleTimer?.invalidate()
        checkpointTimer?.invalidate()
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
    }

    /// Any reader input: a page turn, scroll, tap or key. Starts or extends counting.
    func input() {
        guard isActive else { return }
        lastInput = .now
        if spanStart == nil {
            if let other = Self.counting, other !== self { other.flush() }
            Self.counting = self
            spanStart = .now
            startCheckpoints()
        }
        scheduleIdleCheck()
    }

    func progressChanged(to progress: Double) {
        defer { lastProgress = progress }
        guard isActive else { return }
        guard hasBaseline else { hasBaseline = true; return }
        guard ReadingMath.isPageStep(from: lastProgress, to: progress, maxStep: maxStep) else { return }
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
        save(now: .now)
        stopCounting()
    }

    /// Saves what was counted so far and keeps counting from now if the reader is still active;
    /// otherwise stops counting without saving again.
    func checkpoint() {
        let now = Date.now
        save(now: now)
        if spanStart != nil && now.timeIntervalSince(lastInput) < ReadingMath.idleCutoff {
            spanStart = now
        } else {
            stopCounting()
        }
    }

    /// Stops counting without saving: no span is open and no timers run until the next input.
    private func stopCounting() {
        idleTimer?.invalidate()
        idleTimer = nil
        checkpointTimer?.invalidate()
        checkpointTimer = nil
        spanStart = nil
    }

    /// Saves the span from `spanStart` to its counted end and the pages since the last save.
    private func save(now: Date) {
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
        pages = 0
        coveredProgress = 0
    }

    private func startCheckpoints() {
        checkpointTimer?.invalidate()
        checkpointTimer = Timer.scheduledTimer(withTimeInterval: ReadingMath.checkpointInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkpoint() }
        }
    }

    private func scheduleIdleCheck() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: ReadingMath.idleCutoff, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
    }
}
