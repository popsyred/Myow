import SwiftUI

@Observable
@MainActor
final class SystemModel: WidgetModel {
    var cpu: Double = 0
    var memory: Double = 0
    var memoryGB: Double = 0

    override var refresh: Refresh { .seconds(3) }

    private var previous: (user: Double, system: Double, idle: Double, nice: Double)?

    override func tick() async {
        cpu = sampleCPU()
        let (fraction, used) = sampleMemory()
        memory = fraction
        memoryGB = used
    }

    /// CPU load is a delta between two samples of the kernel's tick counters,
    /// so the first tick after a suspend reads 0 rather than a bogus spike.
    private func sampleCPU() -> Double {
        var info = host_cpu_load_info()
        // HOST_CPU_LOAD_INFO_COUNT is a C macro built from sizeof(), which
        // doesn't survive the Swift importer — compute it here instead.
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return cpu }

        let user = Double(info.cpu_ticks.0)
        let system = Double(info.cpu_ticks.1)
        let idle = Double(info.cpu_ticks.2)
        let nice = Double(info.cpu_ticks.3)
        defer { previous = (user, system, idle, nice) }

        guard let last = previous else { return 0 }
        let busy = (user - last.user) + (system - last.system) + (nice - last.nice)
        let total = busy + (idle - last.idle)
        return total > 0 ? busy / total : 0
    }

    private func sampleMemory() -> (Double, Double) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return (memory, memoryGB) }

        let page = Double(vm_kernel_page_size)
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        // Matches what Activity Monitor calls "Memory Used".
        let used = (Double(stats.active_count)
                    + Double(stats.wire_count)
                    + Double(stats.compressor_page_count)) * page
        return (used / total, used / 1_073_741_824)
    }
}

enum SystemWidget {
    static let kind = WidgetKind.of(
        "system", "System", icon: "cpu",
        detail: "CPU and memory use, read straight from the kernel.",
        cadence: "Every 5 seconds", category: "Your Mac",
        size: CGSize(width: 200, height: 110),
        model: { SystemModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 10) {
            bar(label: "CPU", value: model.cpu,
                detail: model.cpu.formatted(.percent.precision(.fractionLength(0))))
            bar(label: "Memory", value: model.memory,
                detail: String(format: "%.1f GB", model.memoryGB))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func bar(label: String, value: Double, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Caption(text: label)
                Spacer()
                Text(detail).font(.system(size: 10, weight: .medium)).monospacedDigit()
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(value > 0.85 ? Color.orange : Color.accentColor)
                        .frame(width: max(2, geometry.size.width * min(1, value)))
                }
            }
            .frame(height: 5)
        }
    }
}
