import SwiftUI

/// A habit you tick off, and the streak that comes with it.
///
/// The ticked days live in the placement's own options, so they travel with the
/// widget and survive a restart without any storage of its own. Clicking is the
/// only thing that ever changes it — the daily wake-up exists solely so the
/// streak stops counting when you miss a day.
@Observable
@MainActor
final class HabitModel: WidgetModel, Configurable {
    var label = "Habit"
    private(set) var days: Set<String> = []
    private var placement: Placement?
    var now = Date()

    /// Once an hour, purely so "today" rolls over on its own.
    override var refresh: Refresh { .seconds(3600) }

    func configure(_ placement: Placement) {
        self.placement = placement
        label = placement.options["label"] ?? "Habit"
        days = Set((placement.options["days"] ?? "")
            .split(separator: ",")
            .map { String($0) }
            .filter { !$0.isEmpty })
    }

    override func tick() async { now = Date() }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private func key(_ date: Date) -> String { Self.formatter.string(from: date) }

    var doneToday: Bool { days.contains(key(Date())) }

    /// Consecutive days ending today — or yesterday, so a streak isn't declared
    /// broken before the day is over.
    var streak: Int {
        let calendar = Calendar.current
        var count = 0
        var cursor = Date()
        if !days.contains(key(cursor)) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor),
                  days.contains(key(yesterday)) else { return 0 }
            cursor = yesterday
        }
        while days.contains(key(cursor)) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return count
    }

    /// The last seven days, oldest first, for the row of dots.
    var week: [(day: String, done: Bool)] {
        let calendar = Calendar.current
        return (0..<7).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: Date()) else { return nil }
            let initial = date.formatted(.dateTime.weekday(.narrow))
            return (initial, days.contains(key(date)))
        }
    }

    func toggleToday() {
        let today = key(Date())
        if days.contains(today) { days.remove(today) } else { days.insert(today) }
        guard var placement else { return }
        // Keep the file small: a year of history is plenty for a streak.
        placement.options["days"] = days.sorted().suffix(370).joined(separator: ",")
        self.placement = placement
        Store.shared.update(placement)
    }
}

enum HabitWidget {
    static let kind = WidgetKind.of(
        "habit", "Habit", icon: "flame",
        detail: "Tick off a daily habit and keep the streak. Click the circle to mark today.",
        cadence: "Only when you tick it", category: "Productivity",
        size: CGSize(width: 210, height: 125),
        interactive: true,
        model: { HabitModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 7) {
            Caption(text: model.label)

            HStack(spacing: 10) {
                Button {
                    model.toggleToday()
                } label: {
                    Image(systemName: model.doneToday ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 26))
                        .foregroundStyle(model.doneToday ? Color.green : Theme.secondary)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(model.streak)")
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Image(systemName: "flame.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(model.streak > 0 ? .orange : Theme.tertiary)
                    }
                    Text(model.streak == 1 ? "day streak" : "day streak")
                        .font(.system(size: 10)).foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                ForEach(Array(model.week.enumerated()), id: \.offset) { _, day in
                    VStack(spacing: 3) {
                        Circle()
                            .fill(day.done ? Color.green : Color.secondary.opacity(0.25))
                            .frame(width: 7, height: 7)
                        Text(day.day)
                            .font(.system(size: 8)).foregroundStyle(Theme.tertiary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
