import SwiftUI

/// Headlines from any RSS or Atom feed.
///
/// Parsed with `XMLParser` rather than a dependency, and only the handful of
/// fields a headline needs. Fetching happens off the main thread; the parse is
/// small enough to go with it.
@Observable
@MainActor
final class FeedModel: WidgetModel, Configurable {
    struct Item: Identifiable {
        let id = UUID()
        let title: String
        let date: Date?
    }

    var items: [Item] = []
    var source = "Feed"
    var status = "Set a feed address in options"

    private var url: URL?

    override var refresh: Refresh { .seconds(900) }

    func configure(_ placement: Placement) {
        let text = placement.options["url"] ?? ""
        source = placement.options["title"] ?? "Feed"
        let newURL = text.isEmpty ? nil : URL(string: text)
        guard newURL != url else { return }
        url = newURL
        items = []
        status = newURL == nil ? "Set a feed address in options" : "Loading…"
        run()
    }

    override func tick() async {
        guard let url else { return }
        let parsed = await Task.detached(priority: .utility) {
            Self.load(url)
        }.value

        guard let parsed else {
            if items.isEmpty { status = "Couldn't read that feed" }
            return
        }
        items = parsed.prefix(5).map { Item(title: $0.0, date: $0.1) }
        status = items.isEmpty ? "Feed has no items" : ""
    }

    /// Pulls out `<item><title>` (RSS) and `<entry><title>` (Atom) alike.
    nonisolated private static func load(_ url: URL) -> [(String, Date?)]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() else { return nil }
        return reader.items
    }


/// Nested inside the model it would inherit `@MainActor`, and this runs on a
/// detached task by design.
private nonisolated final class Reader: NSObject, XMLParserDelegate {
    var items: [(String, Date?)] = []
    private var inItem = false
    private var element = ""
    private var title = ""
    private var stamp = ""

    func parser(_ parser: XMLParser, didStartElement name: String,
                namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        element = name
        if name == "item" || name == "entry" {
            inItem = true
            title = ""; stamp = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inItem else { return }
        switch element {
        case "title": title += string
        case "pubDate", "published", "updated": stamp += string
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String,
                namespaceURI: String?, qualifiedName: String?) {
        if name == "item" || name == "entry" {
            let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { items.append((clean, Self.date(stamp))) }
            inItem = false
        }
        element = ""
    }

    /// Feeds use RFC 822 or ISO 8601, and plenty use neither properly.
    private static func date(_ text: String) -> Date? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: clean) { return date }
        let rfc = DateFormatter()
        rfc.locale = Locale(identifier: "en_US_POSIX")
        rfc.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return rfc.date(from: clean)
    }
}
}

enum FeedWidget {
    static let kind = WidgetKind.of(
        "feed", "Headlines", icon: "newspaper",
        detail: "The latest few headlines from any RSS or Atom feed.",
        cadence: "Every 15 minutes", category: "Info",
        size: CGSize(width: 260, height: 150),
        model: { FeedModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 6) {
            Caption(text: model.source)

            if model.items.isEmpty {
                Text(model.status)
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(model.items) { item in
                    HStack(alignment: .top, spacing: 6) {
                        Circle().fill(Theme.tertiary).frame(width: 3, height: 3)
                            .padding(.top, 5)
                        Text(item.title)
                            .font(.system(size: 11))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
