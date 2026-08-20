import SwiftUI

/// One click to your tools — ChatGPT, Claude, an app, a folder, anything.
///
/// Deliberately a launcher rather than a usage meter. Only tools that keep a
/// local transcript can be measured (Claude Code does, which is what the Claude
/// Session widget reads); ChatGPT and the rest keep everything server-side, so
/// there is nothing honest to count. Opening them in one click is the part that
/// actually saves time.
///
/// Entirely inert: no timer, no network, no work at all until you click.
@Observable
@MainActor
final class LaunchModel: WidgetModel, Configurable {
    struct Shortcut: Identifiable {
        let id = UUID()
        let label: String
        let target: String
        let symbol: String
    }

    var shortcuts: [Shortcut] = []
    var title = "Open"

    override var refresh: Refresh { .never }

    func configure(_ placement: Placement) {
        title = placement.options["title"] ?? "Open"
        let raw = placement.options["links"] ?? Self.defaults
        shortcuts = raw.split(separator: "\n").compactMap { line in
            // label | target | optional SF Symbol
            let parts = line.split(separator: "|", maxSplits: 2).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard parts.count >= 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
            return Shortcut(label: parts[0], target: parts[1],
                            symbol: parts.count > 2 && !parts[2].isEmpty ? parts[2] : "arrow.up.right")
        }
    }

    static let defaults = """
        ChatGPT | https://chatgpt.com | bubble.left.and.text.bubble.right
        Claude | https://claude.ai | sparkles
        Gemini | https://gemini.google.com | diamond
        """

    func open(_ shortcut: Shortcut) {
        let target = shortcut.target
        if let url = URL(string: target), url.scheme != nil {
            NSWorkspace.shared.open(url)
        } else {
            // A bare path: an app, a folder or a file.
            NSWorkspace.shared.open(URL(fileURLWithPath: (target as NSString).expandingTildeInPath))
        }
    }
}

enum LaunchWidget {
    static let kind = WidgetKind.of(
        "launch", "Quick Launch", icon: "square.grid.2x2.fill",
        detail: "One-click shortcuts to sites, apps or folders. Costs nothing until you click.",
        cadence: "Never — it just sits there", category: "Productivity",
        size: CGSize(width: 220, height: 130),
        interactive: true,
        model: { LaunchModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 6) {
            Caption(text: model.title)

            if model.shortcuts.isEmpty {
                Text("Add shortcuts in options")
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary)
            } else {
                ForEach(model.shortcuts) { shortcut in
                    Button {
                        model.open(shortcut)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: shortcut.symbol)
                                .font(.system(size: 12)).frame(width: 18)
                                .foregroundStyle(.tint)
                            Text(shortcut.label).font(.system(size: 12)).clamped()
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
