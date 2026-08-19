import AppKit

/// The single heartbeat for every widget in the app.
///
/// This is the file that decides whether MYOW costs 0.1% CPU or 3%. Four rules:
///
///  1. One timer for the whole app, never one per widget.
///  2. Ticks land on wall-clock boundaries, so every widget on the same cadence
///     shares one wakeup instead of scattering N of them across the second.
///  3. Generous leeway (10% of the interval) lets macOS coalesce our wakeup with
///     other system work instead of powering up the CPU just for us.
///  4. Everything suspends when no widget is visible, the screen is locked, or
///     the machine is asleep — which is most of a working day, since the desktop
///     spends it covered by other windows.
@MainActor
final class Scheduler {
    static let shared = Scheduler()

    /// Every registered widget. `period == 0` means push-driven: it never fires
    /// on the timer, but it still gets caught up when the desktop reappears.
    private struct Entry {
        let model: WidgetModel
        let period: Int
        /// Wall-clock time this widget is next owed a refresh. Tracked per widget
        /// rather than inferred from the clock: the timer carries 10% leeway, so
        /// a 60-second widget can fire up to six seconds past the minute and a
        /// `now % 60 == 0` test would simply skip it — for that whole minute.
        var due: Double = 0
    }

    private var entries: [ObjectIdentifier: Entry] = [:]
    private var timer: DispatchSourceTimer?
    private var base = 0

    /// Which desktop panels can currently be seen, by window.
    ///
    /// One boolean can't answer this on a multi-display Mac: each panel reports
    /// its own occlusion, so a covered laptop screen would switch off the
    /// widgets on a second monitor in plain sight, depending on which
    /// notification arrived last.
    private var visibleWindows: Set<ObjectIdentifier> = []

    /// Total timer firings since launch — the number the perf HUD shows.
    private(set) var wakeups = 0
    private(set) var running = false

    /// Set by each desktop window from its own occlusion state.
    private(set) var visible = false

    func setVisible(_ showing: Bool, for window: ObjectIdentifier) {
        let before = visibleWindows.isEmpty
        if showing { visibleWindows.insert(window) } else { visibleWindows.remove(window) }
        visible = !visibleWindows.isEmpty
        if before != visibleWindows.isEmpty { sync() }
    }

    private var locked = false { didSet { sync() } }
    private var asleep = false { didSet { sync() } }

    /// True when nothing should be doing work. Push-driven widgets check this
    /// too, so a file watcher doesn't keep parsing behind a covered desktop.
    var gated: Bool { !visible || locked || asleep }

    /// On battery saver we stretch every cadence rather than stopping outright,
    /// so widgets stay correct but stop costing much.
    private var stretch: Int { ProcessInfo.processInfo.isLowPowerModeEnabled ? 4 : 1 }

    private init() { observeSystem() }

    // MARK: - Registration

    func add(_ model: WidgetModel) {
        model.start()
        entries[ObjectIdentifier(model)] = makeEntry(model)
        rebuild()
        model.run()  // paint something immediately rather than waiting a cycle
    }

    private func makeEntry(_ model: WidgetModel) -> Entry {
        var period = 0
        if case .seconds(let s) = model.refresh, s > 0 { period = Self.quantize(s) }
        return Entry(model: model, period: period, due: Self.nextBoundary(period))
    }

    /// The next clean multiple of `period` on the wall clock, so widgets sharing
    /// a cadence share a wakeup instead of scattering across the second.
    private static func nextBoundary(_ period: Int) -> Double {
        guard period > 0 else { return .greatestFiniteMagnitude }
        let interval = Double(period)
        let now = Date().timeIntervalSince1970
        return (now / interval).rounded(.down) * interval + interval
    }

    /// A widget changed its own cadence — the picture widget switching between a
    /// single image and a slideshow, for example. Re-register it in place.
    func reschedule(_ model: WidgetModel) {
        let key = ObjectIdentifier(model)
        guard entries[key] != nil else { return }
        entries[key] = makeEntry(model)
        rebuild()
    }

    func remove(_ model: WidgetModel) {
        model.stop()
        Metrics.shared.forget(model.metricID)
        entries[ObjectIdentifier(model)] = nil
        rebuild()
    }

    // MARK: - Timer

    private func rebuild() {
        base = entries.values.map(\.period).filter { $0 > 0 }.reduce(0, Self.gcd)
        stop()
        sync()
    }

    private func sync() {
        (!gated && base > 0) ? start() : stop()
    }

    private func start() {
        guard timer == nil, base > 0 else { return }

        let interval = Double(base * stretch)
        let now = Date().timeIntervalSince1970
        // Fire on the next clean multiple of `interval` so 60s widgets all land
        // on the same minute boundary, not wherever the app happened to launch.
        let firstFire = (now / interval).rounded(.down) * interval + interval

        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + (firstFire - now),
                   repeating: interval,
                   leeway: .milliseconds(Int(interval * 100)))
        t.setEventHandler { MainActor.assumeIsolated { Scheduler.shared.fire() } }
        t.resume()
        timer = t
        running = true

        // The desktop just came back. Refresh what is genuinely stale — *not*
        // everything: waking every widget on each reveal meant Weather and
        // GitHub hit the network every time another window was moved off the
        // desktop, which on a laptop is dozens of pointless requests an hour.
        fire(catchUp: true)
    }

    private func stop() {
        timer?.cancel()
        timer = nil
        running = false
    }

    private func fire(catchUp: Bool = false) {
        if !catchUp { wakeups += 1 }
        let now = Date().timeIntervalSince1970
        let factor = stretch

        for (key, entry) in entries where entry.period > 0 {
            let interval = Double(entry.period * factor)
            // A quarter-period of slack: enough to absorb the timer's leeway,
            // far too little to let a widget fire twice in one cycle.
            guard now >= entry.due - interval * 0.25 else { continue }
            entry.model.run()
            entries[key]?.due = (now / interval).rounded(.down) * interval + interval
        }
    }

    // MARK: - Gating

    private func observeSystem() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.willSleepNotification,
                              object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Scheduler.shared.asleep = true }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification,
                              object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Scheduler.shared.asleep = false }
        }
        workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification,
                              object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Scheduler.shared.asleep = true }
        }
        workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification,
                              object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Scheduler.shared.asleep = false }
        }

        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(forName: .init("com.apple.screenIsLocked"),
                                object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Scheduler.shared.locked = true }
        }
        distributed.addObserver(forName: .init("com.apple.screenIsUnlocked"),
                                object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Scheduler.shared.locked = false }
        }

        // Low Power Mode changes the interval, so the timer has to be rebuilt.
        NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { Scheduler.shared.rebuild() }
        }
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int {
        b == 0 ? a : gcd(b, a % b)
    }

    /// Cadences are rounded up to this ladder before the GCD is taken.
    ///
    /// Without it, one 3-second widget beside one 5-second widget gives a GCD of
    /// 1 and the timer fires 60 times a minute to serve two widgets. Snapping to
    /// the ladder keeps the shared divisor large — here, both land on 5s and the
    /// timer fires 12 times a minute instead.
    private static let ladder = [1, 5, 15, 30, 60, 300, 900, 1800, 3600]

    private static func quantize(_ seconds: Int) -> Int {
        ladder.first { $0 >= seconds } ?? 3600
    }
}
