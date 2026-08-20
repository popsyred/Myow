import EventKit
import SwiftUI

/// Upcoming calendar events.
///
/// EventKit posts a notification whenever anything in the calendar database
/// changes, so this reloads on edit rather than polling. The timer is only a
/// slow safety net for events simply becoming "now".
@Observable
@MainActor
final class CalendarModel: WidgetModel {
    struct Entry: Identifiable {
        let id: String
        let title: String
        let start: Date
        let allDay: Bool
        let tint: Color
    }

    var entries: [Entry] = []
    var needsAccess = false

    override var refresh: Refresh { .seconds(300) }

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

    override func tick() async { await reload() }

    private func reload() async {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            needsAccess = true
            entries = []
            return
        }
        needsAccess = false

        let now = Date()
        guard let horizon = Calendar.current.date(byAdding: .day, value: 14, to: now) else { return }
        let predicate = store.predicateForEvents(withStart: now, end: horizon, calendars: nil)

        entries = store.events(matching: predicate)
            .filter { !$0.isAllDay || Calendar.current.isDateInToday($0.startDate) }
            .sorted { $0.startDate < $1.startDate }
            .prefix(4)
            .map { event in
                Entry(id: event.eventIdentifier ?? UUID().uuidString,
                      title: event.title ?? "Untitled",
                      start: event.startDate,
                      allDay: event.isAllDay,
                      tint: event.calendar.map { Color(nsColor: NSColor(cgColor: $0.cgColor) ?? .controlAccentColor) }
                          ?? .accentColor)
            }
    }
}

enum CalendarWidget {
    static let kind = WidgetKind.of(
        "calendar", "Calendar", icon: "calendar",
        detail: "Your next few events. Reloads when the calendar changes, not on a timer.",
        cadence: "When your calendar changes", category: "Time",
        size: CGSize(width: 250, height: 140),
        model: { CalendarModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 7) {
            Caption(text: "Up next")

            if model.needsAccess {
                Text("Allow calendar access in Privacy & Security → Calendars.")
                    .font(.system(size: 10)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if model.entries.isEmpty {
                Text("Nothing scheduled").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            } else {
                ForEach(model.entries) { entry in
                    HStack(spacing: 7) {
                        Capsule().fill(entry.tint).frame(width: 3, height: 22)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(entry.title).font(.system(size: 11, weight: .medium)).clamped()
                            Text(entry.allDay
                                 ? "All day"
                                 : entry.start.formatted(.dateTime.weekday().hour().minute()))
                                .font(.system(size: 10)).foregroundStyle(Theme.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
