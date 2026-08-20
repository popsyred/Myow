import SwiftUI

/// The time somewhere else. Ticks on the minute, like the local clock.
@Observable
@MainActor
final class WorldClockModel: WidgetModel, Configurable {
    var label = "Tokyo"
    var zone = TimeZone(identifier: "Asia/Tokyo") ?? .current
    var now = Date()

    override var refresh: Refresh { .seconds(60) }

    func configure(_ placement: Placement) {
        if let identifier = placement.options["zone"], let found = TimeZone(identifier: identifier) {
            zone = found
        }
        let fallback = zone.identifier.split(separator: "/").last.map(String.init) ?? zone.identifier
        let name = placement.options["label"] ?? ""
        label = name.isEmpty ? fallback.replacingOccurrences(of: "_", with: " ") : name
        now = Date()
    }

    override func tick() async { now = Date() }

    /// `.timeZone()` on a FormatStyle *displays* the zone; converting into it
    /// means setting the style's `timeZone` property instead.
    var timeText: String {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.timeZone = zone
        return now.formatted(style)
    }

    var dateText: String {
        var style = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide)
        style.timeZone = zone
        return now.formatted(style)
    }

    /// Hours ahead or behind local time, for the caption.
    var offsetText: String {
        let delta = zone.secondsFromGMT(for: now) - TimeZone.current.secondsFromGMT(for: now)
        if delta == 0 { return "same time" }
        let hours = Double(delta) / 3600
        let rendered = hours == hours.rounded()
            ? String(Int(hours))
            : String(format: "%.1f", hours)
        return delta > 0 ? "+\(rendered)h" : "\(rendered)h"
    }
}

enum WorldClockWidget {
    static let kind = WidgetKind.of(
        "worldclock", "World Clock", icon: "globe",
        detail: "The time in another city, with the offset from yours.",
        cadence: "Every minute", category: "Time",
        size: CGSize(width: 200, height: 110),
        model: { WorldClockModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Caption(text: model.label)
                Spacer()
                Text(model.offsetText)
                    .font(.system(size: 10)).foregroundStyle(Theme.tertiary)
            }
            Text(model.timeText)
                .font(.system(size: 38, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text(model.dateText)
                .font(.system(size: 11)).foregroundStyle(Theme.secondary).clamped()
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
