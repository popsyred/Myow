import EventKit
import SwiftUI

/// The one meeting that matters: the next one, and how long you have.
///
/// Calendar shows a list; this answers "when do I have to stop what I'm doing".
/// It ticks once a minute only so the countdown stays honest, and reloads
/// immediately when the calendar itself changes.
@Observable
@MainActor
final class NextMeetingModel: WidgetModel {
    var title = ""
    var startsAt: Date?
    var location = ""
    var needsAccess = false
    var now = Date()

    override var refresh: Refresh { .seconds(60) }

    private let store = EKEventStore()
    private var token: NSObjectProtocol?

    override func start() {
        token = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: .main
        ) { _ in MainActor.assumeIsolated { self.run() } }

        Task {
            _ = try? await store.requestFullAccessToEvents()
            await reload()
        }
    }

    override func stop() {
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
    }

    override func tick() async {
        now = Date()
        await reload()
    }

    /// Minutes until it starts. Negative once it has begun.
    var minutesAway: Int? {
        guard let startsAt else { return nil }
        return Int(startsAt.timeIntervalSince(now) / 60)
    }

    var countdown: String {
        guard let minutes = minutesAway else { return "" }
        if minutes < 0 { return "Happening now" }
        if minutes == 0 { return "Starting now" }
        if minutes < 60 { return "in \(minutes) min" }
        let hours = minutes / 60
        if hours < 24 { return minutes % 60 == 0 ? "in \(hours)h" : "in \(hours)h \(minutes % 60)m" }
        return "in \(hours / 24) day\(hours / 24 == 1 ? "" : "s")"
    }

    var soon: Bool { (minutesAway ?? .max) <= 10 }

    private func reload() async {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            needsAccess = true
            title = ""
            return
        }
        needsAccess = false

        // Look back a little so a meeting already under way still counts.
        let from = Date().addingTimeInterval(-30 * 60)
        guard let horizon = Calendar.current.date(byAdding: .day, value: 7, to: from) else { return }
        let predicate = store.predicateForEvents(withStart: from, end: horizon, calendars: nil)

        let next = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.endDate > Date() }
            .min { $0.startDate < $1.startDate }

        let newTitle = next?.title ?? ""
        if title != newTitle { title = newTitle }
        if startsAt != next?.startDate { startsAt = next?.startDate }
        let newLocation = next?.location ?? ""
        if location != newLocation { location = newLocation }
    }
}

enum NextMeetingWidget {
    static let kind = WidgetKind.of(
        "nextmeeting", "Next Meeting", icon: "person.2",
        detail: "The next thing in your calendar and how long you have before it.",
        cadence: "Every minute", category: "Time",
        size: CGSize(width: 240, height: 120),
        model: { NextMeetingModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 4) {
            Caption(text: "Next meeting")

            if model.needsAccess {
                Text("Allow calendar access in Privacy & Security → Calendars.")
                    .font(.system(size: 10)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if model.title.isEmpty {
                Text("Nothing scheduled").font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                Text("Enjoy it").font(.system(size: 10)).foregroundStyle(Theme.tertiary)
            } else {
                Text(model.countdown)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .foregroundStyle(model.soon ? Color.orange : Color.primary)
                Text(model.title).font(.system(size: 12, weight: .medium)).clamped()
                HStack(spacing: 5) {
                    if let startsAt = model.startsAt {
                        Text(startsAt, format: .dateTime.hour().minute())
                            .monospacedDigit()
                    }
                    if !model.location.isEmpty {
                        Text("·")
                        Text(model.location).clamped()
                    }
                }
                .font(.system(size: 10)).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
