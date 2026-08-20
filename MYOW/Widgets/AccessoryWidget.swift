import IOKit
import SwiftUI

/// Battery level of wireless accessories — Magic Mouse, Keyboard, Trackpad.
///
/// Read straight from the IO registry, which is where macOS itself gets these
/// numbers. Devices publish their level as a property, so this is a cheap
/// dictionary read rather than a Bluetooth conversation.
///
/// Only accessories that report a level appear. AirPods talk over a different
/// protocol and are not covered.
@Observable
@MainActor
final class AccessoryModel: WidgetModel {
    struct Device: Identifiable {
        let id: String
        let name: String
        let percent: Int
        var symbol: String {
            let lower = name.lowercased()
            if lower.contains("mouse") { return "magicmouse" }
            if lower.contains("trackpad") { return "magictrackpad" }
            if lower.contains("keyboard") { return "keyboard" }
            return "battery.50"
        }
    }

    var devices: [Device] = []

    /// Accessory batteries move slowly; a quarter of an hour is generous.
    override var refresh: Refresh { .seconds(900) }

    override func tick() async {
        let found = await Task.detached(priority: .utility) { Self.scan() }.value
        guard found.map(\.id) != devices.map(\.id)
                || found.map(\.percent) != devices.map(\.percent) else { return }
        devices = found
    }

    nonisolated private static func scan() -> [Device] {
        var iterator: io_iterator_t = 0
        let matching = IOServiceMatching("AppleDeviceManagementHIDEventService")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }

        var found: [Device] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var raw: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &raw, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let properties = raw?.takeRetainedValue() as? [String: Any],
                  // Wired and built-in devices simply have no battery key.
                  let percent = properties["BatteryPercent"] as? Int
            else { continue }

            let name = properties["Product"] as? String ?? "Accessory"
            let serial = properties["SerialNumber"] as? String ?? name
            found.append(Device(id: serial, name: name, percent: percent))
        }
        return found.sorted { $0.percent < $1.percent }
    }
}

enum AccessoryWidget {
    static let kind = WidgetKind.of(
        "accessories", "Accessories", icon: "magicmouse",
        detail: "Battery level of your wireless mouse, keyboard and trackpad.",
        cadence: "Every 15 minutes", category: "Your Mac",
        size: CGSize(width: 220, height: 120),
        model: { AccessoryModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 7) {
            Caption(text: "Accessories")

            if model.devices.isEmpty {
                Text("No wireless accessories connected")
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(model.devices) { device in
                    HStack(spacing: 8) {
                        Image(systemName: device.symbol)
                            .font(.system(size: 12)).frame(width: 16)
                        Text(device.name).font(.system(size: 11)).clamped()
                        Spacer(minLength: 4)
                        Text("\(device.percent)%")
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(device.percent <= 20 ? Color.red : Theme.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
