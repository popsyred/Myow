import SwiftUI

/// Where one widget instance sits on the desktop.
struct Placement: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: String
    var x: Double = 60
    var y: Double = 60
    var screen: Int = 0
    /// Hardware ID of the display this belongs to. Screen *indexes* shuffle when
    /// you plug or unplug a monitor; this doesn't.
    var display: String?
    var opacity: Double = 1
    /// Explicit size. `nil` means "whatever the widget kind was designed at".
    /// Optional so layouts written before free resizing still decode.
    var width: Double?
    var height: Double?
    /// Text scale, 1 = the widget's designed size. Resizing a widget reflows it;
    /// this is the separate knob for making its *contents* bigger or smaller.
    var scale: Double?
    /// Free-form per-instance settings (photo folder, note text, coordinates…).
    var options: [String: String] = [:]

    func size(default fallback: CGSize) -> CGSize {
        CGSize(width: width ?? fallback.width, height: height ?? fallback.height)
    }

    /// Clamped so a stray value in a hand-edited layout file can't produce a
    /// widget scaled to nothing or off the screen.
    var textScale: Double { min(2, max(0.6, scale ?? 1)) }
}

/// The user's layout, plus the live model for each placed widget.
@Observable
@MainActor
final class Store {
    static let shared = Store()

    private(set) var placements: [Placement] = []

    /// True when no saved layout existed — used to show the gallery once.
    private(set) var isFirstRun = false

    /// Edit mode makes the desktop windows clickable so widgets can be dragged.
    /// Set from anywhere to open a widget's options sheet in the gallery.
    var configuring: Placement?

    /// Hides every widget without removing them — for screen sharing, a
    /// screenshot, or simply wanting the desktop back for an hour. Hidden
    /// widgets are also fully suspended, so this costs nothing while it lasts.
    var hidden = UserDefaults.standard.bool(forKey: "myow.hidden") {
        didSet {
            UserDefaults.standard.set(hidden, forKey: "myow.hidden")
            NotificationCenter.default.post(name: .myowHiddenChanged, object: nil)
        }
    }

    var editing = false { didSet { NotificationCenter.default.post(name: .myowEditingChanged, object: nil) } }

    /// Built eagerly whenever placements change — never lazily from inside a
    /// SwiftUI body, which would mutate state during view update.
    private var models: [UUID: WidgetModel] = [:]

    /// Saved arrangements, so a laptop desk and a docked desk can differ.
    private var layoutsFolder: URL {
        let url = file.deletingLastPathComponent().appendingPathComponent("Layouts", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    var savedLayouts: [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: layoutsFolder,
                                                                  includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted()
    }

    func saveLayout(named name: String) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, let data = try? JSONEncoder().encode(placements) else { return }
        try? data.write(to: layoutsFolder.appendingPathComponent("\(clean).json"), options: .atomic)
    }

    func deleteLayout(named name: String) {
        try? FileManager.default.removeItem(at: layoutsFolder.appendingPathComponent("\(name).json"))
    }

    /// Swaps the whole desktop over. Models for widgets that are going away are
    /// stopped properly rather than left running with nothing to draw into.
    func applyLayout(named name: String) {
        let url = layoutsFolder.appendingPathComponent("\(name).json")
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode([Placement].self, from: data) else { return }

        for model in models.values { Scheduler.shared.remove(model) }
        models.removeAll()
        placements = saved
        reconcile()
        placements.forEach(spawn)
        save()
    }

    private let file: URL = {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MYOW", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("layout.json")
    }()

    func model(for placement: Placement) -> WidgetModel? { models[placement.id] }

    func placements(onScreen index: Int) -> [Placement] {
        placements.filter { $0.screen == index }
    }

    // MARK: - Mutation

    func add(_ kind: WidgetKind, screen: Int = 0) {
        var placement = Placement(kind: kind.id, screen: screen)
        placement.display = NSScreen.screens.indices.contains(screen)
            ? NSScreen.screens[screen].myowDisplayID : nil
        // Cascade new widgets so they don't stack on top of each other.
        placement.x = 60 + Double(placements.count % 5) * 30
        placement.y = 60 + Double(placements.count % 5) * 30
        placements.append(placement)
        spawn(placement)
        reconcile()      // keep it inside the screen it landed on
        save()
    }

    func remove(_ placement: Placement) {
        if let model = models.removeValue(forKey: placement.id) {
            Scheduler.shared.remove(model)
        }
        placements.removeAll { $0.id == placement.id }
        save()
    }

    func update(_ placement: Placement, persist: Bool = true) {
        guard let i = placements.firstIndex(where: { $0.id == placement.id }) else { return }
        placements[i] = placement
        // Options may have changed — let the widget pick them up live rather than
        // waiting for a relaunch.
        (models[placement.id] as? Configurable)?.configure(placement)
        if persist { save() }
    }

    /// Options live on the placement, so a widget reads its own configuration
    /// without needing its own storage.
    func option(_ placement: Placement, _ key: String, default fallback: String = "") -> String {
        placement.options[key] ?? fallback
    }

    // MARK: - Screens

    /// Keeps every widget on a display that exists, and inside its usable area.
    ///
    /// Two things go wrong otherwise. `screen` is an index into
    /// `NSScreen.screens`, so unplugging a monitor renumbers everything and a
    /// widget can end up assigned to a screen that is no longer there. And a
    /// position chosen on a 2560×1440 display puts the widget off the edge of a
    /// 1470×956 laptop panel, where you can't drag it back. This runs at launch
    /// and on every display change, and pulls everything back into view.
    func reconcile() {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        var changed = false

        for index in placements.indices {
            var placement = placements[index]

            // Prefer the display it actually belongs to; fall back to its old
            // index, then to the main screen.
            let target: Int
            if let id = placement.display,
               let match = screens.firstIndex(where: { $0.myowDisplayID == id }) {
                target = match
            } else if screens.indices.contains(placement.screen) {
                target = placement.screen
            } else {
                target = 0
            }
            let screen = screens[target]

            // Clamp inside the *visible* frame so nothing hides under the menu
            // bar or behind the Dock.
            let kindSize = Catalog.kind(placement.kind)?.size ?? CGSize(width: 200, height: 120)
            let chrome = (Catalog.kind(placement.kind)?.bare ?? false) ? 0 : WidgetChrome.padding * 2
            let box = placement.size(default: kindSize)
            let width = box.width + chrome
            let height = box.height + chrome

            let top = screen.frame.maxY - screen.visibleFrame.maxY
            let bottom = screen.visibleFrame.minY - screen.frame.minY
            let left = screen.visibleFrame.minX - screen.frame.minX
            let right = screen.frame.maxX - screen.visibleFrame.maxX

            let x = min(max(left, placement.x), max(left, screen.frame.width - right - width))
            let y = min(max(top, placement.y), max(top, screen.frame.height - bottom - height))

            if placement.screen != target || placement.display != screen.myowDisplayID
                || placement.x != x || placement.y != y {
                placement.screen = target
                placement.display = screen.myowDisplayID
                placement.x = x
                placement.y = y
                placements[index] = placement
                changed = true
            }
        }
        if changed { save() }
    }

    /// Move one widget to another display, keeping it in view there.
    func move(_ placement: Placement, toScreen index: Int) {
        guard NSScreen.screens.indices.contains(index) else { return }
        var moved = placement
        moved.screen = index
        moved.display = NSScreen.screens[index].myowDisplayID
        update(moved)
        reconcile()
    }

    // MARK: - Persistence

    func load() {
        if let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([Placement].self, from: data) {
            placements = saved
        } else {
            isFirstRun = true
            // First run: something on screen immediately beats an empty desktop.
            placements = [
                Placement(kind: "clock", x: 60, y: 60),
                Placement(kind: "claude", x: 60, y: 200),
            ]
            save()   // otherwise the first layout only lands on the first edit
        }
        reconcile()
        placements.forEach(spawn)
        CustomWidget.writeExampleIfNeeded()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(placements) else { return }
        try? data.write(to: file, options: .atomic)
        // Desktop panels recompute which regions accept clicks.
        NotificationCenter.default.post(name: .myowLayoutChanged, object: nil)
    }

    private func spawn(_ placement: Placement) {
        guard models[placement.id] == nil,
              let kind = Catalog.kind(placement.kind) else { return }
        let model = kind.make()
        model.metricID = placement.id.uuidString
        if let configurable = model as? Configurable {
            configurable.configure(placement)
        }
        models[placement.id] = model
        Scheduler.shared.add(model)
    }
}

/// Widgets that read per-instance options implement this.
@MainActor
protocol Configurable: AnyObject {
    func configure(_ placement: Placement)
}

extension Notification.Name {
    static let myowEditingChanged = Notification.Name("myow.editing")
    static let myowLayoutChanged = Notification.Name("myow.layout")
    static let myowHiddenChanged = Notification.Name("myow.hidden")
}
