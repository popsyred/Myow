import EventKit
import SwiftUI

/// Your open reminders, soonest first.
///
/// Same deal as Calendar: EventKit tells us when anything changes, so this
/// reloads on edit instead of polling. The slow timer only exists so a reminder
/// that becomes overdue re-colours itself without you touching anything.
@Observable
@MainActor
final class RemindersModel: WidgetModel {
    struct Entry: Identifiable {
        let id: String
        let title: String
        let due: Date?
        let overdue: Bool
        let tint: Color
    }

    var entries: [Entry] = []
    var needsAccess = false
    var total = 0

    override var refresh: Refresh { .seconds(900) }

    private let store = EKEventStore()
    private var token: NSObjectProtocol?

    override func start() {
        token = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: .main
        ) { _ in MainActor.assumeIsolated { self.run() } }

        Task {
            _ = try? await store.requestFullAccessToReminders()
            await reload()
        }
    }

    override func stop() {
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
    }

    override func tick() async { await reload() }

    private func reload() async {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            needsAccess = true
            entries = []
            return
        }
        needsAccess = false

        let predicate = store.predicateForIncompleteReminders(
            withDueDateStarting: nil, ending: nil, calendars: nil)

        // The EventKit call is callback-based and runs off the main thread; wrap
        // it once here rather than leaking that shape into the view.
        let found: [EKReminder] = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { continuation.resume(returning: $0 ?? []) }
        }

        let now = Date()
        let sorted = found.sorted { a, b in
            switch (a.dueDateComponents?.date, b.dueDateComponents?.date) {
            case let (x?, y?): return x < y
            case (_?, nil):    return true    // dated ones first
            case (nil, _?):    return false
            default:           return (a.title ?? "") < (b.title ?? "")
            }
        }

        total = sorted.count
        entries = sorted.prefix(4).map { reminder in
            let due = reminder.dueDateComponents?.date
            return Entry(id: reminder.calendarItemIdentifier,
                         title: reminder.title ?? "Untitled",
                         due: due,
                         overdue: due.map { $0 < now } ?? false,
                         tint: reminder.calendar.map {
                             Color(nsColor: NSColor(cgColor: $0.cgColor) ?? .controlAccentColor)
                         } ?? .accentColor)
        }
    }
}

enum RemindersWidget {
    static let kind = WidgetKind.of(
        "reminders", "Reminders", icon: "checklist",
        detail: "Your open reminders, soonest first. Overdue ones stand out.",
        cadence: "When your reminders change", category: "Time",
        size: CGSize(width: 250, height: 140),
        model: { RemindersModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Caption(text: "To do")
                Spacer(minLength: 0)
                if model.total > model.entries.count {
                    Text("+\(model.total - model.entries.count)")
                        .font(.system(size: 10)).foregroundStyle(Theme.tertiary)
                        .monospacedDigit()
                }
            }

            if model.needsAccess {
                Text("Allow access in Privacy & Security → Reminders.")
                    .font(.system(size: 10)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if model.entries.isEmpty {
                Text("Nothing to do").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            } else {
                ForEach(model.entries) { entry in
                    HStack(spacing: 7) {
                        Image(systemName: "circle")
                            .font(.system(size: 9))
                            .foregroundStyle(entry.overdue ? Color.red : entry.tint)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(entry.title).font(.system(size: 11, weight: .medium)).clamped()
                            if let due = entry.due {
                                Text(due.formatted(.dateTime.weekday().hour().minute()))
                                    .font(.system(size: 10))
                                    .foregroundStyle(entry.overdue ? Color.red : Theme.secondary)
                            }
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
