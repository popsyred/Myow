import SwiftUI

/// How much of the day is left — the one number that actually changes how you
/// plan an afternoon.
///
/// Pure arithmetic on the clock. Set your working hours and it measures those
/// instead of midnight to midnight.
@Observable
@MainActor
final class DayProgressModel: WidgetModel, Configurable {
    var now = Date()
    var startHour = 9
    var endHour = 18
    var label = "Workday"

    override var refresh: Refresh { .seconds(300) }

    func configure(_ placement: Placement) {
        startHour = Int(placement.options["start"] ?? "") ?? 9
        endHour = Int(placement.options["end"] ?? "") ?? 18
        label = placement.options["label"] ?? "Workday"
        now = Date()
    }

    override func tick() async { now = Date() }

    private var bounds: (start: Date, end: Date)? {
        let calendar = Calendar.current
        guard endHour > startHour,
              let start = calendar.date(bySettingHour: startHour, minute: 0, second: 0, of: now),
              let end = calendar.date(bySettingHour: endHour, minute: 0, second: 0, of: now)
        else { return nil }
        return (start, end)
    }

    var fraction: Double {
        guard let bounds else { return 0 }
        let total = bounds.end.timeIntervalSince(bounds.start)
        guard total > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(bounds.start) / total))
    }

    /// Before, during, or after — each wants a different sentence.
    var summary: String {
        guard let bounds else { return "Check the hours in options" }
        if now < bounds.start {
            let minutes = Int(bounds.start.timeIntervalSince(now) / 60)
            return minutes < 60 ? "starts in \(minutes) min" : "starts in \(minutes / 60)h"
        }
        if now >= bounds.end { return "done for today" }
        let minutes = Int(bounds.end.timeIntervalSince(now) / 60)
        return minutes < 60 ? "\(minutes) min left" : "\(minutes / 60)h \(minutes % 60)m left"
    }

    var percent: Int { Int((fraction * 100).rounded()) }
}

enum DayProgressWidget {
    static let kind = WidgetKind.of(
        "dayprogress", "Day Progress", icon: "chart.bar.fill",
        detail: "How much of your working day is gone, and how much is left.",
        cadence: "Every 5 minutes", category: "Productivity",
        size: CGSize(width: 210, height: 115),
        model: { DayProgressModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 5) {
            Caption(text: model.label)

            Text("\(model.percent)%")
                .font(.system(size: 32, weight: .semibold, design: .rounded))
                .monospacedDigit()

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(model.fraction > 0.85 ? Color.orange : Color.accentColor)
                        .frame(width: max(2, geometry.size.width * model.fraction))
                }
            }
            .frame(height: 5)

            Text(model.summary)
                .font(.system(size: 11)).foregroundStyle(Theme.secondary)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
