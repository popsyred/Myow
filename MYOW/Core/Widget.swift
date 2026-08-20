import SwiftUI

/// How often a widget wants to be woken up.
///
/// `.never` is the good one: the widget subscribes to a system notification in
/// `start()` and costs nothing until something actually happens.
enum Refresh {
    case never
    case seconds(Int)
}

/// Base class for every widget's data.
///
/// Deliberately not `@Observable` — subclasses carry that themselves, so their
/// own properties are tracked without fighting macro inheritance.
@MainActor
class WidgetModel {
    /// Stable id used for the performance HUD. Set by the host.
    var metricID = ""

    var refresh: Refresh { .never }

    /// Subscribe to push sources here. Called once when the widget appears.
    func start() {}

    /// Called by the shared scheduler on this widget's cadence.
    func tick() async {}

    /// Unsubscribe. Called when the widget is removed.
    func stop() {}

    private var hasPainted = false

    /// Runs `tick()` and records what it cost.
    ///
    /// Push sources call this directly, so the gate lives here rather than only
    /// in the timer — otherwise a file-watching widget would keep working while
    /// the desktop is covered. The first run always goes through so the widget
    /// paints something instead of appearing blank until the desktop is shown.
    func run() {
        guard !Scheduler.shared.gated || !hasPainted else { return }
        hasPainted = true

        Task { @MainActor in
            let start = ContinuousClock.now
            await tick()
            let d = start.duration(to: .now).components
            Metrics.shared.record(metricID,
                                  seconds: Double(d.seconds) + Double(d.attoseconds) / 1e18)
        }
    }
}

/// A widget type the user can add. One `WidgetKind` per entry in the gallery.
struct WidgetKind: Identifiable {
    let id: String
    let name: String
    let icon: String
    /// One line shown under the name in the gallery.
    let detail: String
    /// How often it updates, in words rather than seconds — "Every minute",
    /// "When your battery changes". The gallery shows this instead of making
    /// someone guess what a widget will cost them.
    let cadence: String
    /// Which gallery group it belongs to. Fourteen cards in one grid is a wall;
    /// four short groups can be scanned.
    let category: String
    let size: CGSize
    /// True for user-authored JSON widgets, so the gallery can offer edit/delete.
    let custom: Bool
    /// Has controls you click. The desktop panel stays click-through everywhere
    /// except over these, so buttons work without turning on edit mode.
    let interactive: Bool
    /// Draws its own content edge to edge — no padding, no card behind it.
    /// A picture should *be* the widget, not sit inside one.
    let bare: Bool
    let make: @MainActor () -> WidgetModel
    let view: @MainActor (WidgetModel) -> AnyView

    /// Type-safe registration. The force-cast is safe by construction: `make`
    /// and `view` are always paired for the same concrete type.
    static func of<M: WidgetModel, V: View>(
        _ id: String,
        _ name: String,
        icon: String,
        detail: String = "",
        cadence: String = "",
        category: String = "Other",
        size: CGSize = CGSize(width: 220, height: 120),
        custom: Bool = false,
        interactive: Bool = false,
        bare: Bool = false,
        model: @escaping @MainActor () -> M,
        @ViewBuilder view: @escaping @MainActor (M) -> V
    ) -> WidgetKind {
        WidgetKind(id: id, name: name, icon: icon, detail: detail,
                   cadence: cadence, category: category, size: size,
                   custom: custom, interactive: interactive, bare: bare,
                   make: model,
                   view: { AnyView(view($0 as! M)) })
    }
}

/// Everything the user can add. Built-ins plus whatever JSON widgets they wrote.
@MainActor
enum Catalog {
    /// Built once and cached. Rebuilding these arrays on every lookup was
    /// allocating twice per widget per render — `kind(_:)` sits in the hot path
    /// of every desktop repaint.
    static let builtin: [WidgetKind] = [
        ClockWidget.kind,
        NowPlayingWidget.kind,
        ClaudeWidget.kind,
        SystemWidget.kind,
        BatteryWidget.kind,
        PhotoWidget.kind,
        WeatherWidget.kind,
        NoteWidget.kind,
        CalendarWidget.kind,
        DiskWidget.kind,
        NetworkWidget.kind,
        CountdownWidget.kind,
        WorldClockWidget.kind,
        GitHubWidget.kind,
        TimerWidget.kind,
        SunWidget.kind,
        RemindersWidget.kind,
        NextMeetingWidget.kind,
        FeedWidget.kind,
        GitWidget.kind,
        AccessoryWidget.kind,
        LaunchWidget.kind,
        DayProgressWidget.kind,
        HabitWidget.kind,
    ]

    /// Kinds with something to configure per placement. Lived in the gallery
    /// before; the desktop toolbar needs it too, so it belongs here.
    /// Gallery groups, in the order they are shown.
    static let categories = ["Time", "Productivity", "Media", "Your Mac", "Info", "Yours", "Other"]

    static let configurable: Set<String> =
        ["photo", "weather", "note", "countdown", "worldclock", "github",
         "timer", "sun", "feed", "git",
         "launch", "dayprogress", "habit"]

    private static var ordered: [WidgetKind] = []
    private static var index: [String: WidgetKind] = [:]

    static var all: [WidgetKind] {
        if ordered.isEmpty { rebuild() }
        return ordered
    }

    static func kind(_ id: String) -> WidgetKind? {
        if index.isEmpty { rebuild() }
        return index[id]
    }

    /// Called when the user's JSON widgets change on disk.
    static func invalidate() {
        ordered = []
        index = [:]
    }

    private static func rebuild() {
        ordered = builtin + CustomWidget.installed
        index = Dictionary(ordered.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
    }
}

/// Per-widget cost, surfaced in the settings window.
///
/// Making the cost visible is the point: community widget authors optimise
/// what they can see.
@Observable
@MainActor
final class Metrics {
    static let shared = Metrics()

    struct Row { var ticks = 0; var seconds: Double = 0 }
    private(set) var rows: [String: Row] = [:]

    func record(_ id: String, seconds: Double) {
        guard !id.isEmpty else { return }
        var row = rows[id] ?? Row()
        row.ticks += 1
        row.seconds += seconds
        rows[id] = row
    }

    /// Average milliseconds of work per tick.
    func averageMS(_ id: String) -> Double {
        guard let r = rows[id], r.ticks > 0 else { return 0 }
        return r.seconds / Double(r.ticks) * 1000
    }

    func forget(_ id: String) { rows[id] = nil }
}
