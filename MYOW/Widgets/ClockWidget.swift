import SwiftUI

@Observable
@MainActor
final class ClockModel: WidgetModel {
    var now = Date()

    /// A minute, not a second. Because ticks are aligned to wall-clock
    /// boundaries, this fires exactly when the displayed minute changes.
    override var refresh: Refresh { .seconds(60) }

    override func tick() async { now = Date() }
}

enum ClockWidget {
    static let kind = WidgetKind.of(
        "clock", "Clock", icon: "clock",
        detail: "Time and date. Updates on the minute.",
        cadence: "Every minute", category: "Time",
        size: CGSize(width: 200, height: 110),
        model: { ClockModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 2) {
            Text(model.now, format: .dateTime.hour().minute())
                .font(.system(size: 44, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text(model.now, format: .dateTime.weekday(.wide).day().month(.wide))
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
                .clamped()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
