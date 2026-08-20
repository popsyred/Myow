import SwiftUI

/// A widget defined by a JSON file — no Swift, no rebuild.
///
/// Drop a `.json` file into ~/Library/Application Support/MYOW/Widgets and it
/// shows up in the gallery. The data layer is open (HTTP or a shell command);
/// the render layer stays native, which is what keeps custom widgets as cheap
/// as the built-in ones.
struct WidgetSpec: Codable, Identifiable {
    var id: String
    var name: String
    var detail: String = ""
    var icon: String = "square.dashed"
    var width: Double = 200
    var height: Double = 110
    /// Seconds between refreshes. 0 means never.
    var refresh: Int = 300
    /// Draw without the card background — for widgets meant to sit straight on
    /// the wallpaper, the way Picture does.
    var bare: Bool?
    /// "leading", "center" or "trailing".
    var align: String?
    var spacing: Double?
    var source: Source?
    var view: [Node] = []

    struct Source: Codable {
        /// "http" or "shell"
        var type: String
        var url: String?
        /// Dot path into the JSON response, e.g. "current.temperature_2m"
        var path: String?
        var command: String?
        /// Sent with the request — this is where an API token goes.
        var headers: [String: String]?
    }

    /// One row of the widget. Exactly one of these fields drives the row.
    struct Node: Codable {
        var text: String?
        var symbol: String?
        var gauge: Double?
        var divider: Bool?
        var spacer: Bool?
        var size: Double?
        var weight: String?
        var opacity: Double?
        /// Named colour: primary, secondary, accent, red, orange, yellow,
        /// green, blue, purple, pink, white.
        var color: String?
        /// A bar with `max` set fills from the live value instead of a constant,
        /// so a widget can show "42 of 100" as a bar without any scripting.
        var max: Double?
    }
}

@Observable
@MainActor
final class CustomModel: WidgetModel {
    var value = "—"
    let spec: WidgetSpec

    init(spec: WidgetSpec) {
        self.spec = spec
        super.init()
    }

    override var refresh: Refresh { spec.refresh > 0 ? .seconds(spec.refresh) : .never }

    override func tick() async {
        guard let source = spec.source else { return }
        switch source.type {
        case "http":  value = await fetchHTTP(source)
        case "shell": value = await runShell(source)
        default:      value = "—"
        }
    }

    private func fetchHTTP(_ source: WidgetSpec.Source) async -> String {
        guard let string = source.url, let url = URL(string: string) else { return "—" }
        var request = URLRequest(url: url)
        for (field, content) in source.headers ?? [:] {
            request.setValue(content, forHTTPHeaderField: field)
        }
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return value }
        guard let path = source.path else { return String(decoding: data, as: UTF8.self) }
        let root = try? JSONSerialization.jsonObject(with: data)
        return Self.describe(Self.dig(root, path))
    }

    /// The escape hatch. Anything a widget can't express declaratively, it can
    /// shell out for. Treat third-party widgets that use this as untrusted code.
    private func runShell(_ source: WidgetSpec.Source) async -> String {
        guard let command = source.command else { return "—" }
        return await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", command]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return "—" }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
    }

    nonisolated private static func dig(_ root: Any?, _ path: String) -> Any? {
        var current = root
        for part in path.split(separator: ".") {
            if let dictionary = current as? [String: Any] {
                current = dictionary[String(part)]
            } else if let array = current as? [Any], let index = Int(part),
                      array.indices.contains(index) {
                current = array[index]
            } else {
                return nil
            }
        }
        return current
    }

    nonisolated private static func describe(_ any: Any?) -> String {
        switch any {
        case let value as String: value
        case let value as Int:    String(value)
        case let value as Double: value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
        case let value as Bool:   value ? "yes" : "no"
        default: "—"
        }
    }
}

/// Renders a spec's node list as real SwiftUI.
struct CustomWidgetView: View {
    let model: CustomModel

    private var horizontal: HorizontalAlignment {
        switch model.spec.align {
        case "center": .center
        case "trailing": .trailing
        default: .leading
        }
    }

    private var frameAlignment: Alignment {
        switch model.spec.align {
        case "center": .top
        case "trailing": .topTrailing
        default: .topLeading
        }
    }

    var body: some View {
        VStack(alignment: horizontal, spacing: model.spec.spacing ?? 4) {
            ForEach(Array(model.spec.view.enumerated()), id: \.offset) { _, node in
                row(node)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: frameAlignment)
    }

    @ViewBuilder private func row(_ node: WidgetSpec.Node) -> some View {
        if node.divider == true {
            Divider().opacity(0.4)
        } else if node.spacer == true {
            Spacer(minLength: 0)
        } else if let symbol = node.symbol {
            Image(systemName: symbol)
                .font(.system(size: node.size ?? 18))
                .foregroundStyle(Self.color(node.color) ?? Color.primary)
                .opacity(node.opacity ?? 1)
        } else if node.gauge != nil || node.max != nil {
            ProgressView(value: fraction(node))
                .progressViewStyle(.linear)
                .tint(Self.color(node.color) ?? .accentColor)
        } else if let text = node.text {
            Text(text.replacingOccurrences(of: "{{value}}", with: model.value))
                .font(.system(size: node.size ?? 13,
                              weight: node.weight == "bold" ? .bold : .regular,
                              design: .rounded))
                .foregroundStyle(Self.color(node.color) ?? Color.primary)
                .opacity(node.opacity ?? 1)
                .clamped()
        }
    }

    /// A bar with `max` reads the live value; without one it is a fixed level.
    private func fraction(_ node: WidgetSpec.Node) -> Double {
        guard let ceiling = node.max, ceiling > 0 else {
            return min(1, Swift.max(0, node.gauge ?? 0))
        }
        let digits = model.value.filter { $0.isNumber || $0 == "." || $0 == "-" }
        let numeric = Double(digits) ?? 0
        return min(1, Swift.max(0, numeric / ceiling))
    }

    static func color(_ name: String?) -> Color? {
        switch name {
        case "primary": Color.primary
        case "secondary": Theme.secondary
        case "accent": .accentColor
        case "red": .red
        case "orange": .orange
        case "yellow": .yellow
        case "green": .green
        case "blue": .blue
        case "purple": .purple
        case "pink": .pink
        case "white": .white
        default: nil
        }
    }
}

@MainActor
enum CustomWidget {
    static var folder: URL {
        let url = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MYOW/Widgets", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private(set) static var installed: [WidgetKind] = load()

    static func reload() {
        cachedSpecs = nil
        installed = load()
        Catalog.invalidate()
    }

    private static var cachedSpecs: [WidgetSpec]?

    /// The raw specs, for the editor. `installed` is the same set compiled into
    /// renderable widget kinds.
    ///
    /// Cached: this is read from SwiftUI view bodies, and re-listing the folder
    /// and decoding every file on each render is real work for no reason.
    static func specs() -> [WidgetSpec] {
        if let cachedSpecs { return cachedSpecs }
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil)) ?? []
        let loaded = files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(WidgetSpec.self, from: Data(contentsOf: $0)) }
            .sorted { $0.name < $1.name }
        cachedSpecs = loaded
        return loaded
    }

    static func file(for id: String) -> URL {
        folder.appendingPathComponent("\(id).json")
    }

    @discardableResult
    static func save(_ spec: WidgetSpec) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(spec),
              (try? data.write(to: file(for: spec.id), options: .atomic)) != nil
        else { return false }
        reload()
        return true
    }

    static func delete(_ id: String) {
        try? FileManager.default.removeItem(at: file(for: id))
        // Anything already on the desktop using this kind has nothing to render.
        for placement in Store.shared.placements where placement.kind == id {
            Store.shared.remove(placement)
        }
        reload()
    }

    private static func load() -> [WidgetKind] {
        specs().map { spec in
            WidgetKind.of(
                spec.id, spec.name, icon: spec.icon,
                detail: spec.detail.isEmpty ? "Custom widget" : spec.detail,
                cadence: spec.refresh > 0 ? Self.spoken(spec.refresh) : "Never — it stays put",
                category: "Yours",
                size: CGSize(width: spec.width, height: spec.height),
                custom: true,
                bare: spec.bare ?? false,
                model: { CustomModel(spec: spec) },
                view: { CustomWidgetView(model: $0) }
            )
        }
    }

    /// Seconds turned into something a person would say.
    static func spoken(_ seconds: Int) -> String {
        switch seconds {
        case ..<60:   "Every \(seconds) seconds"
        case 60:      "Every minute"
        case ..<3600: "Every \(seconds / 60) minutes"
        case 3600:    "Every hour"
        default:      "Every \(seconds / 3600) hours"
        }
    }

    /// Written on first launch so there's a working example to copy.
    static func writeExampleIfNeeded() {
        let example = folder.appendingPathComponent("example-uptime.json")
        guard !FileManager.default.fileExists(atPath: example.path) else { return }
        let json = """
        {
          "id": "example-uptime",
          "name": "Uptime",
          "icon": "clock.arrow.circlepath",
          "width": 190,
          "height": 90,
          "refresh": 60,
          "source": { "type": "shell", "command": "uptime | sed 's/.*up //; s/, [0-9]* user.*//'" },
          "view": [
            { "text": "UPTIME", "size": 10, "opacity": 0.6 },
            { "text": "{{value}}", "size": 18, "weight": "bold" }
          ]
        }
        """
        try? json.write(to: example, atomically: true, encoding: .utf8)
    }
}
