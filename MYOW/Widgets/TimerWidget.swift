import SwiftUI

/// A countdown timer you can actually click.
///
/// Follows the Now Playing pattern exactly: one second while it runs, and
/// `.never` the moment it is paused or finished. A stopped timer costs nothing,
/// so leaving one on the desktop all day is free.
@Observable
@MainActor
final class TimerModel: WidgetModel, Configurable {
    /// Seconds the timer was set to.
    private(set) var duration: Double = 25 * 60
    /// Seconds left when it was last paused, or the full duration if never run.
    private var remainingAtPause: Double = 25 * 60
    private var startedAt: Date?
    var now = Date()

    var running: Bool { startedAt != nil }

    override var refresh: Refresh { running ? .seconds(1) : .never }

    var remaining: Double {
        guard let startedAt else { return remainingAtPause }
        return max(0, remainingAtPause - now.timeIntervalSince(startedAt))
    }

    var progress: Double { duration > 0 ? 1 - remaining / duration : 0 }
    var finished: Bool { remaining <= 0 && !running }

    func configure(_ placement: Placement) {
        let minutes = Double(placement.options["minutes"] ?? "") ?? 25
        let newDuration = max(1, minutes) * 60
        guard newDuration != duration else { return }
        duration = newDuration
        if !running { remainingAtPause = newDuration }
    }

    override func tick() async {
        now = Date()
        // Reaching zero is the end of the work, so stop asking to be woken.
        if remaining <= 0 { stopRunning() }
    }

    func toggle() {
        if running {
            remainingAtPause = remaining
            stopRunning()
        } else {
            if remainingAtPause <= 0 { remainingAtPause = duration }
            startedAt = Date()
            now = startedAt!
            Scheduler.shared.reschedule(self)
        }
    }

    func reset() {
        remainingAtPause = duration
        stopRunning()
    }

    private func stopRunning() {
        guard startedAt != nil else { return }
        startedAt = nil
        Scheduler.shared.reschedule(self)
    }

    var clock: String {
        let total = Int(remaining.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

enum TimerWidget {
    static let kind = WidgetKind.of(
        "timer", "Timer", icon: "timer",
        detail: "A countdown you start from the desktop. Costs nothing while it's stopped.",
        cadence: "Live while it runs", category: "Time",
        size: CGSize(width: 200, height: 130),
        interactive: true,
        model: { TimerModel() }
    ) { model in
        VStack(spacing: 8) {
            Text(model.clock)
                .font(.system(size: 40, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(model.finished ? Color.orange : Color.primary)

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(model.finished ? Color.orange : Color.accentColor)
                        .frame(width: max(2, geometry.size.width * model.progress))
                }
            }
            .frame(height: 4)

            HStack(spacing: 22) {
                Button {
                    model.toggle()
                } label: {
                    Image(systemName: model.running ? "pause.fill" : "play.fill")
                        .font(.system(size: 17))
                        .frame(width: 28, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    model.reset()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 13))
                        .frame(width: 28, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
