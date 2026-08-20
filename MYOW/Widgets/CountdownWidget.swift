import SwiftUI

/// Days until a date you pick. Pure arithmetic — no I/O at all.
@Observable
@MainActor
final class CountdownModel: WidgetModel, Configurable {
    var label = "Countdown"
    var target: Date?
    var now = Date()

    override var refresh: Refresh { .seconds(900) }

    func configure(_ placement: Placement) {
        label = placement.options["label"] ?? "Countdown"
        target = Self.parse(placement.options["date"] ?? "")
        now = Date()
    }

    override func tick() async { now = Date() }

    /// Days remaining, counted in whole calendar days so "tomorrow" reads 1
    /// regardless of the time of day.
    var days: Int? {
        guard let target else { return nil }
        let calendar = Calendar.current
        return calendar.dateComponents([.day],
                                       from: calendar.startOfDay(for: now),
                                       to: calendar.startOfDay(for: target)).day
    }

    nonisolated static func parse(_ text: String) -> Date? {
        guard !text.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: text)
    }
}

enum CountdownWidget {
    static let kind = WidgetKind.of(
        "countdown", "Countdown", icon: "calendar.badge.clock",
        detail: "Days until a date you choose. Costs nothing — it's just arithmetic.",
        cadence: "Every 15 minutes", category: "Time",
        size: CGSize(width: 190, height: 110),
        model: { CountdownModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 3) {
            Caption(text: model.label)
            if let days = model.days {
                Text("\(abs(days))")
                    .font(.system(size: 38, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(days == 0 ? "Today"
                     : days > 0 ? (days == 1 ? "day to go" : "days to go")
                     : (days == -1 ? "day ago" : "days ago"))
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary)
            } else {
                Text("Set a date").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                Text("Options → date").font(.system(size: 10)).foregroundStyle(Theme.tertiary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
