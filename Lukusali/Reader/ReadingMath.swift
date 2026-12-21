import Foundation

/// Pure arithmetic for reading activity: days, idle time, page steps and time left.
nonisolated enum ReadingMath {
    /// After this long without input, reading time stops counting.
    static let idleCutoff: TimeInterval = 300
    /// A forward move of at most this much of the book counts as one page; more is a jump.
    static let maxPageStep = 0.02
    /// While reading is counted, the counted part is saved this often, so a quit or crash loses little.
    static let checkpointInterval: TimeInterval = 60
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

    /// The largest forward step that counts as one page. A paged book of few pages moves more than
    /// `maxPageStep` per page, so one page of it is always allowed.
    static func maxPageStep(pageCount: Int?) -> Double {
        guard let pageCount, pageCount >= 2 else { return maxPageStep }
        return max(maxPageStep, 1.0 / Double(pageCount - 1) + 1e-6)
    }

    static func isPageStep(from old: Double, to new: Double, maxStep: Double) -> Bool {
        let step = new - old
        return step > 0 && step <= maxStep + 1e-9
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
