import SwiftUI

/// Free space on the startup disk. A cheap stat call every 15 minutes.
@Observable
@MainActor
final class DiskModel: WidgetModel {
    var free: Int64 = 0
    var total: Int64 = 0

    var used: Int64 { max(0, total - free) }
    var fraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    override var refresh: Refresh { .seconds(900) }

    /// Off the main thread, deliberately.
    ///
    /// `volumeAvailableCapacityForImportantUsage` is the number Finder shows —
    /// it counts space macOS could reclaim — but getting it is not a `statfs`:
    /// it goes through CacheDelete, matches IOKit services and validates the
    /// APFS volume, tens of milliseconds of work. On the main actor that is a
    /// visible stall every fifteen minutes, so it runs detached and only the
    /// two resulting numbers come back.
    override func tick() async {
        let capacity = await Task.detached(priority: .utility) { () -> (Int64, Int64)? in
            let keys: Set<URLResourceKey> = [
                .volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey,
            ]
            guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys)
            else { return nil }
            return (Int64(values.volumeAvailableCapacityForImportantUsage ?? 0),
                    Int64(values.volumeTotalCapacity ?? 0))
        }.value
        guard let capacity else { return }
        if free != capacity.0 { free = capacity.0 }
        if total != capacity.1 { total = capacity.1 }
    }
}

enum DiskWidget {
    static let kind = WidgetKind.of(
        "disk", "Disk", icon: "internaldrive",
        detail: "Free space on your startup disk.",
        cadence: "Every 15 minutes", category: "Your Mac",
        size: CGSize(width: 200, height: 100),
        model: { DiskModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 6) {
            Caption(text: "Disk")
            Text(format(model.free))
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .monospacedDigit()
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(model.fraction > 0.9 ? Color.orange : Color.accentColor)
                        .frame(width: max(2, geometry.size.width * model.fraction))
                }
            }
            .frame(height: 5)
            Text("free of \(format(model.total))")
                .font(.system(size: 10)).foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func format(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useGB, .useTB]
        return formatter.string(fromByteCount: bytes)
    }
}
