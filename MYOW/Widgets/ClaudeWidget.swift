import SwiftUI

/// Token usage, cost, and session countdown for Claude Code.
///
/// Everything comes from the JSONL transcripts Claude Code already writes to
/// `~/.claude/projects`. No API key, no network, no polling: FSEvents fires when
/// a line is appended, and we read only the bytes that were added since last
/// time rather than re-parsing megabytes of history.
@Observable
@MainActor
final class ClaudeModel: WidgetModel {
    var input = 0
    var output = 0
    var cacheWrite = 0
    var cacheRead = 0
    var cost: Double = 0
    var messages = 0
    var modelName = ""
    var sessionEnds: Date?
    var now = Date()

    var totalTokens: Int { input + output + cacheWrite + cacheRead }

    /// A minute: enough for the countdown, and it catches the midnight rollover.
    /// Actual usage updates arrive via FSEvents, not this.
    override var refresh: Refresh { .seconds(60) }

    nonisolated private static let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/projects")

    private var offsets: [String: UInt64] = [:]
    private var stamps: [Date] = []
    private var dayStart = Calendar.current.startOfDay(for: .now)
    private var watcher: FolderWatcher?
    private var scanning = false

    override func start() {
        watcher = FolderWatcher(paths: [Self.root.path]) { [weak self] in
            MainActor.assumeIsolated { self?.run() }
        }
    }

    override func stop() {
        watcher?.cancel()
        watcher = nil
    }

    override func tick() async {
        now = Date()

        // New day: zero the counters and re-read from the top so "today" is right.
        let today = Calendar.current.startOfDay(for: now)
        if today != dayStart {
            dayStart = today
            offsets = [:]
            (input, output, cacheWrite, cacheRead, cost, messages) = (0, 0, 0, 0, 0, 0)
            stamps = []
        }

        guard !scanning else { return }
        scanning = true
        defer { scanning = false }

        let (delta, newOffsets) = await Task.detached(priority: .utility) { [offsets, dayStart] in
            Self.scan(offsets: offsets, since: dayStart)
        }.value

        input += delta.input
        output += delta.output
        cacheWrite += delta.cacheWrite
        cacheRead += delta.cacheRead
        cost += delta.cost
        messages += delta.messages
        if !delta.modelName.isEmpty { modelName = delta.modelName }
        offsets = newOffsets

        // Claude's paid plans use a rolling 5-hour session window, so the block
        // ends five hours after its first message.
        stamps.append(contentsOf: delta.stamps)
        let cutoff = now.addingTimeInterval(-5 * 3600)
        stamps = stamps.filter { $0 > cutoff }
        sessionEnds = stamps.min().map { $0.addingTimeInterval(5 * 3600) }
    }

    // MARK: - Parsing

    private struct Delta {
        var input = 0, output = 0, cacheWrite = 0, cacheRead = 0
        var cost: Double = 0
        var messages = 0
        var modelName = ""
        var stamps: [Date] = []

        /// Nested in a `@MainActor` class, so its implicit init inherits that
        /// isolation — and `scan` builds one off the main thread on purpose.
        nonisolated init() {}
    }

    /// $ per million tokens. Cache writes bill at 1.25x input for the 5-minute
    /// TTL and 2x for the 1-hour TTL; cache reads bill at 0.1x.
    private struct Price { let input: Double; let output: Double }
    nonisolated private static let prices: [String: Price] = [
        "claude-opus-5":     Price(input: 5,  output: 25),
        "claude-opus-4-8":   Price(input: 5,  output: 25),
        "claude-opus-4-7":   Price(input: 5,  output: 25),
        "claude-opus-4-6":   Price(input: 5,  output: 25),
        "claude-sonnet-5":   Price(input: 3,  output: 15),
        "claude-sonnet-4-6": Price(input: 3,  output: 15),
        "claude-haiku-4-5":  Price(input: 1,  output: 5),
        "claude-fable-5":    Price(input: 10, output: 50),
    ]

    nonisolated private static func scan(
        offsets: [String: UInt64], since: Date
    ) -> (Delta, [String: UInt64]) {
        var delta = Delta()
        var offsets = offsets

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()

        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        else { return (delta, offsets) }

        for case let url as URL in walker where url.pathExtension == "jsonl" {
            guard let handle = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? handle.close() }

            let size = (try? handle.seekToEnd()) ?? 0
            // A truncated or replaced file means our offset is meaningless.
            var start = offsets[url.path] ?? 0
            if size < start { start = 0 }
            guard size > start else { offsets[url.path] = size; continue }

            try? handle.seek(toOffset: start)
            guard let chunk = try? handle.readToEnd(), !chunk.isEmpty else { continue }

            // Claude may be mid-write; only consume up to the last complete line
            // and leave the offset short so we pick up the rest next time.
            guard let lastBreak = chunk.lastIndex(of: 0x0A) else { continue }
            let complete = chunk[...lastBreak]
            offsets[url.path] = start + UInt64(complete.count)

            for line in complete.split(separator: 0x0A) where !line.isEmpty {
                guard
                    let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                    let message = object["message"] as? [String: Any],
                    let usage = message["usage"] as? [String: Any],
                    let raw = object["timestamp"] as? String,
                    let stamp = formatter.date(from: raw) ?? plain.date(from: raw),
                    stamp >= since
                else { continue }

                let inputTokens = usage["input_tokens"] as? Int ?? 0
                let outputTokens = usage["output_tokens"] as? Int ?? 0
                let read = usage["cache_read_input_tokens"] as? Int ?? 0

                var write5m = 0
                var write1h = 0
                if let breakdown = usage["cache_creation"] as? [String: Any] {
                    write5m = breakdown["ephemeral_5m_input_tokens"] as? Int ?? 0
                    write1h = breakdown["ephemeral_1h_input_tokens"] as? Int ?? 0
                } else {
                    write5m = usage["cache_creation_input_tokens"] as? Int ?? 0
                }

                let name = message["model"] as? String ?? ""
                let price = prices[name] ?? Price(input: 5, output: 25)

                delta.input += inputTokens
                delta.output += outputTokens
                delta.cacheWrite += write5m + write1h
                delta.cacheRead += read
                delta.messages += 1
                delta.stamps.append(stamp)
                if !name.isEmpty { delta.modelName = name }

                delta.cost += (Double(inputTokens) * price.input
                               + Double(outputTokens) * price.output
                               + Double(write5m) * price.input * 1.25
                               + Double(write1h) * price.input * 2.00
                               + Double(read) * price.input * 0.10) / 1_000_000
            }
        }
        return (delta, offsets)
    }
}

enum ClaudeWidget {
    static let kind = WidgetKind.of(
        "claude", "Claude Session", icon: "sparkles",
        detail: "Tokens, cost and session countdown from your Claude Code transcripts.",
        cadence: "As you use Claude Code", category: "Info",
        size: CGSize(width: 240, height: 140),
        model: { ClaudeModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Caption(text: "Claude today")
                Spacer()
                if !model.modelName.isEmpty {
                    Text(short(model.modelName))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.tertiary)
                }
            }

            Text(tokens(model.totalTokens))
                .font(.system(size: 32, weight: .semibold, design: .rounded))
                .monospacedDigit()

            HStack(spacing: 10) {
                Label(model.cost.formatted(.currency(code: "USD")), systemImage: "dollarsign.circle")
                Label("\(model.messages)", systemImage: "bubble.left.and.bubble.right")
            }
            .font(.system(size: 10))
            .foregroundStyle(Theme.secondary)
            .labelStyle(.titleAndIcon)

            Divider().opacity(0.4)

            HStack(spacing: 4) {
                Image(systemName: "hourglass")
                if let ends = model.sessionEnds, ends > model.now {
                    Text("Session resets in \(countdown(from: model.now, to: ends))")
                } else {
                    Text("No active session")
                }
            }
            .font(.system(size: 10))
            .foregroundStyle(Theme.secondary)
            .clamped()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func tokens(_ value: Int) -> String {
        switch value {
        case 1_000_000...: String(format: "%.1fM", Double(value) / 1_000_000)
        case 1_000...:     String(format: "%.1fK", Double(value) / 1_000)
        default:           "\(value)"
        }
    }

    private static func short(_ name: String) -> String {
        name.replacingOccurrences(of: "claude-", with: "")
    }

    private static func countdown(from: Date, to: Date) -> String {
        let seconds = Int(to.timeIntervalSince(from))
        return "\(seconds / 3600)h \((seconds % 3600) / 60)m"
    }
}
