import IOKit.ps
import SwiftUI

/// Battery state, push-driven.
///
/// IOKit hands us a run-loop source that fires only when the power state
/// actually changes, so this never polls.
@Observable
@MainActor
final class BatteryModel: WidgetModel {
    var percent = 0
    var charging = false
    var pluggedIn = false
    var minutesRemaining: Int?
    var present = false

    override var refresh: Refresh { .never }

    private var source: CFRunLoopSource?

    override func start() {
        read()

        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let model = Unmanaged<BatteryModel>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { model.read() }
        }

        if let created = IOPSNotificationCreateRunLoopSource(
            callback, Unmanaged.passUnretained(self).toOpaque()
        )?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), created, .defaultMode)
            source = created
        }
    }

    override func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode) }
        source = nil
    }

    private func read() {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return }

        for entry in sources {
            guard let description = IOPSGetPowerSourceDescription(snapshot, entry)?
                .takeUnretainedValue() as? [String: Any] else { continue }

            let current = description[kIOPSCurrentCapacityKey] as? Int ?? 0
            let maximum = description[kIOPSMaxCapacityKey] as? Int ?? 100
            percent = maximum > 0 ? Int((Double(current) / Double(maximum)) * 100) : 0
            charging = description[kIOPSIsChargingKey] as? Bool ?? false
            pluggedIn = (description[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue

            let remaining = description[kIOPSTimeToEmptyKey] as? Int ?? -1
            minutesRemaining = remaining > 0 ? remaining : nil
            present = true
            return
        }
        present = false
    }

    var symbol: String {
        guard present else { return "powerplug" }
        if charging { return "battery.100.bolt" }
        switch percent {
        case 90...:  return "battery.100"
        case 60..<90: return "battery.75"
        case 35..<60: return "battery.50"
        case 12..<35: return "battery.25"
        default:      return "battery.0"
        }
    }
}

enum BatteryWidget {
    static let kind = WidgetKind.of(
        "battery", "Battery", icon: "battery.100",
        detail: "Charge level and time remaining. Updates only when power state changes.",
        cadence: "When your battery changes", category: "Your Mac",
        size: CGSize(width: 180, height: 96),
        model: { BatteryModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 4) {
            Caption(text: model.pluggedIn ? "Power adapter" : "Battery")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: model.symbol)
                    .font(.system(size: 20))
                    .foregroundStyle(model.percent <= 15 && !model.charging ? .orange : .primary)
                Text("\(model.percent)%")
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            if let minutes = model.minutesRemaining {
                Text("\(minutes / 60)h \(minutes % 60)m left")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.secondary)
            } else if !model.present {
                Text("No battery").font(.system(size: 10)).foregroundStyle(Theme.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
