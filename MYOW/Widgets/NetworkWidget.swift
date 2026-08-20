import Darwin
import SwiftUI

/// Live network throughput, from the kernel's per-interface byte counters.
///
/// Like the CPU widget this is a delta between two samples, so the first tick
/// after a suspend reads zero rather than reporting hours of traffic as a spike.
@Observable
@MainActor
final class NetworkModel: WidgetModel {
    var down: Double = 0   // bytes per second
    var up: Double = 0

    override var refresh: Refresh { .seconds(5) }

    private var previous: (input: UInt64, output: UInt64, at: Date)?

    override func tick() async {
        let (input, output) = Self.counters()
        let now = Date()
        defer { previous = (input, output, now) }

        guard let last = previous else { return }
        let seconds = now.timeIntervalSince(last.at)
        guard seconds > 0.5, input >= last.input, output >= last.output else { return }

        down = Double(input - last.input) / seconds
        up = Double(output - last.output) / seconds
    }

    /// Sums every physical interface, skipping loopback.
    nonisolated private static func counters() -> (UInt64, UInt64) {
        var input: UInt64 = 0
        var output: UInt64 = 0
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return (0, 0) }
        defer { freeifaddrs(list) }

        var entry: UnsafeMutablePointer<ifaddrs>? = first
        while let current = entry {
            if current.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
               let raw = current.pointee.ifa_data {
                let name = String(cString: current.pointee.ifa_name)
                if !name.hasPrefix("lo") {
                    let data = raw.assumingMemoryBound(to: if_data.self)
                    input += UInt64(data.pointee.ifi_ibytes)
                    output += UInt64(data.pointee.ifi_obytes)
                }
            }
            entry = current.pointee.ifa_next
        }
        return (input, output)
    }
}

enum NetworkWidget {
    static let kind = WidgetKind.of(
        "network", "Network", icon: "arrow.up.arrow.down",
        detail: "Live upload and download speed.",
        cadence: "Every 5 seconds", category: "Your Mac",
        size: CGSize(width: 190, height: 100),
        model: { NetworkModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 8) {
            Caption(text: "Network")
            row("arrow.down", rate(model.down), .accentColor)
            row("arrow.up", rate(model.up), .orange)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func row(_ symbol: String, _ value: String, _ tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(tint)
            Text(value).font(.system(size: 15, weight: .medium, design: .rounded)).monospacedDigit()
            Spacer(minLength: 0)
        }
    }

    private static func rate(_ bytesPerSecond: Double) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: Int64(max(0, bytesPerSecond))) + "/s"
    }
}
