import SwiftUI
import SwiftData

/// Minutes and pages read today, with bars for the last seven days. Counted on this device only.
struct TodayCard: View {
    /// A single-row layout for the iPhone and iPad Library.
    var compact: Bool = false
    @Query(sort: \ReadingDay.day, order: .reverse) private var days: [ReadingDay]

    private func week(at date: Date) -> [(day: Date, seconds: Int, pages: Int)] {
        let recent = Dictionary(days.prefix(14).map { ($0.day, (seconds: $0.seconds, pages: $0.pages)) },
                                uniquingKeysWith: { a, _ in a })
        return ReadingMath.week(days: recent, today: date, calendar: .current)
    }

    var body: some View {
        TimelineView(.everyMinute) { context in
            content(week: week(at: context.date), date: context.date)
        }
    }

    @ViewBuilder
    private func content(week: [(day: Date, seconds: Int, pages: Int)], date: Date) -> some View {
        let today = week.last ?? (day: date, seconds: 0, pages: 0)
        let summary = Text("\(today.seconds / 60) min · \(today.pages) pages").font(.subheadline.weight(.semibold))
        Group {
            if compact {
                HStack(spacing: 12) {
                    Text("Today").font(.caption.weight(.semibold)).foregroundStyle(ReadingRoom.accent)
                    summary
                    Spacer()
                    bars(week).frame(width: 90, height: 20)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Today").font(.caption.weight(.semibold)).foregroundStyle(ReadingRoom.accent)
                    summary
                    bars(week).frame(height: 22)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .modifier(TodayCardBackground(compact: compact))
        .accessibilityElement(children: .combine)
    }

    private func bars(_ week: [(day: Date, seconds: Int, pages: Int)]) -> some View {
        let peak = max(1, week.map(\.seconds).max() ?? 1)
        return HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(week.enumerated()), id: \.offset) { index, day in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(index == week.count - 1 ? ReadingRoom.accent : ReadingRoom.text.opacity(0.2))
                    .frame(maxWidth: .infinity)
                    .frame(height: max(3, 22 * CGFloat(day.seconds) / CGFloat(peak)))
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

private let hourMinuteFormatter: DateComponentsFormatter = {
    let f = DateComponentsFormatter()
    f.allowedUnits = [.hour, .minute]
    f.unitsStyle = .abbreviated
    return f
}()

private let minuteFormatter: DateComponentsFormatter = {
    let f = DateComponentsFormatter()
    f.allowedUnits = [.minute]
    f.unitsStyle = .abbreviated
    return f
}()

/// "3 h 10 min left" at this book's measured reading speed, or nil until it is known.
func timeLeftText(_ book: Book) -> String? {
    guard let measured = ReadingMath.timeLeft(progress: book.progress, readSeconds: book.readSeconds, readProgress: book.readProgress)
    else { return nil }
    let seconds = max(60, measured)
    let formatter = seconds >= 3600 ? hourMinuteFormatter : minuteFormatter
    guard let text = formatter.string(from: seconds) else { return nil }
    return String(localized: "\(text) left")
}

/// On iPhone a plain rounded card; in the Mac sidebar its corners follow the capsule's, less the inset.
private struct TodayCardBackground: ViewModifier {
    var compact: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if compact {
            content.readingRoomCard(radius: 18)
        } else {
            let shape = ConcentricRectangle(corners: .concentric(minimum: 8), isUniform: true)
            content
                .background(ReadingRoom.glassFill, in: shape)
                .overlay(shape.stroke(ReadingRoom.glassStroke, lineWidth: 1))
        }
    }
}
