import Foundation
import Testing

private let utc: Calendar = {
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
        let step = ReadingMath.maxPageStep
        #expect(ReadingMath.isPageStep(from: 0.40, to: 0.401, maxStep: step))
        #expect(ReadingMath.isPageStep(from: 0.40, to: 0.42, maxStep: step))
        #expect(!ReadingMath.isPageStep(from: 0.40, to: 0.43, maxStep: step))
        #expect(!ReadingMath.isPageStep(from: 0.40, to: 0.39, maxStep: step))
        #expect(!ReadingMath.isPageStep(from: 0.40, to: 0.40, maxStep: step))
    }

    @Test func shortPagedBookCountsOnePageNotTwo() {
        let step = ReadingMath.maxPageStep(pageCount: 30)
        #expect(ReadingMath.isPageStep(from: 0, to: 1.0 / 29, maxStep: step))
        #expect(ReadingMath.isPageStep(from: 10.0 / 29, to: 11.0 / 29, maxStep: step))
        #expect(!ReadingMath.isPageStep(from: 10.0 / 29, to: 12.0 / 29, maxStep: step))
    }

    @Test func unknownOrSinglePageCountUsesDefaultStep() {
        #expect(ReadingMath.maxPageStep(pageCount: nil) == 0.02)
        #expect(ReadingMath.maxPageStep(pageCount: 1) == 0.02)
        #expect(ReadingMath.maxPageStep(pageCount: 500) == 0.02)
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
