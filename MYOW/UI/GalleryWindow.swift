import SwiftUI

/// The app's main window.
///
/// Each page owns its own scrolling: the gallery is a `ScrollView`, the rest are
/// grouped `Form`s, which is the native macOS shape for settings-style lists and
/// scrolls itself. Nesting one scroller inside another is what previously made a
/// page scroll away from its own header with no way back, so nothing here wraps
/// a Form or a List in an outer ScrollView.
struct GalleryWindow: View {
    enum Section: String, CaseIterable, Identifiable {
        case gallery = "Gallery"
        case mine = "My Widgets"
        case desktop = "On Desktop"
        case settings = "Settings"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .gallery: "square.grid.2x2"
            case .mine: "hammer"
            case .desktop: "macwindow.on.rectangle"
            case .settings: "gearshape"
            }
        }
    }

    @State private var section: Section = .gallery
    @State private var editing: WidgetSpec?
    @State private var query = ""
    @State private var reloadToken = 0

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $section) { item in
                Label(item.rawValue, systemImage: item.icon).tag(item)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 190)
        } detail: {
            Group {
                switch section {
                case .gallery:  galleryPage
                case .mine:     minePage
                case .desktop:  desktopPage
                case .settings: settingsPage
                }
            }
            .navigationTitle(section.rawValue)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Toggle(isOn: editBinding) {
                        Label("Edit Widgets", systemImage: "hand.draw")
                    }
                    .toggleStyle(.button)
                    .help("Drag widgets around the desktop and resize them")
                }
            }
        }
        .frame(minWidth: 800, minHeight: 520)
        .sheet(item: $editing) { spec in
            WidgetBuilder(spec: spec) { saved in
                CustomWidget.save(saved)
                reloadToken += 1
            }
        }
        .sheet(item: Binding(get: { Store.shared.configuring },
                             set: { Store.shared.configuring = $0 })) {
            WidgetOptions(placement: $0)
        }
    }

    private var editBinding: Binding<Bool> {
        Binding(get: { Store.shared.editing },
                set: { value in
                    Store.shared.editing = value
                    if value { NSApp.activate(ignoringOtherApps: true) }
                })
    }

    // MARK: - Gallery

    private func matches(_ kind: WidgetKind) -> Bool {
        guard !query.isEmpty else { return true }
        return kind.name.localizedCaseInsensitiveContains(query)
            || kind.detail.localizedCaseInsensitiveContains(query)
    }

    private var galleryPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                let builtin = Catalog.builtin.filter(matches)
                let mine = CustomWidget.installed.filter(matches)

                if builtin.isEmpty && mine.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .frame(maxWidth: .infinity, minHeight: 260)
                } else {
                    if !builtin.isEmpty { grid(builtin, title: "Built in") }
                    if !mine.isEmpty { grid(mine, title: "Yours") }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(reloadToken)
        }
        .searchable(text: $query, prompt: "Search widgets")
    }

    private func grid(_ kinds: [WidgetKind], title: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .kerning(0.5)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 236), spacing: 12)],
                      alignment: .leading, spacing: 12) {
                ForEach(kinds) { card($0) }
            }
        }
    }

    private func card(_ kind: WidgetKind) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                Image(systemName: kind.icon)
                    .font(.system(size: 15))
                    .foregroundStyle(.tint)
                    .frame(width: 30, height: 30)
                    .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(kind.name).font(.system(size: 13, weight: .semibold))
                    Text("\(Int(kind.size.width)) × \(Int(kind.size.height))")
                        .font(.system(size: 10)).foregroundStyle(.tertiary).monospacedDigit()
                }
                Spacer(minLength: 0)
            }

            Text(kind.detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Button("Add") { Store.shared.add(kind) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                if kind.custom {
                    Button("Edit") {
                        editing = CustomWidget.specs().first { $0.id == kind.id }
                    }
                    .controlSize(.small)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(13)
        // A fixed height, because a two-line description and a one-line one
        // otherwise give neighbouring cards different sizes in the same row.
        .frame(maxWidth: .infinity, minHeight: 132, maxHeight: 132, alignment: .topLeading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 11))
        .overlay {
            RoundedRectangle(cornerRadius: 11).strokeBorder(.separator, lineWidth: 1)
        }
    }

    // MARK: - My widgets

    private var minePage: some View {
        Form {
            SwiftUI.Section {
                ForEach(CustomWidget.specs()) { spec in
                    HStack(spacing: 10) {
                        Image(systemName: spec.icon).frame(width: 18)
                            .foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(spec.name)
                            Text(spec.source.map { "\($0.type) · every \(spec.refresh)s" } ?? "static")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Edit") { editing = spec }
                        Button(role: .destructive) {
                            CustomWidget.delete(spec.id)
                            reloadToken += 1
                        } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                }
                if CustomWidget.specs().isEmpty {
                    Text("Nothing here yet. New Widget builds one from a web address or a shell command — no Swift, no rebuild.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } header: {
                HStack {
                    Text("Your own widgets")
                    Spacer()
                    Button { newWidget() } label: { Label("New Widget", systemImage: "plus") }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }

            SwiftUI.Section {
                Button("Open widgets folder") { NSWorkspace.shared.open(CustomWidget.folder) }
                Button("Reload from disk") {
                    CustomWidget.reload()
                    reloadToken += 1
                }
            } footer: {
                Text("Widgets are plain .json files — share one by sending the file.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .id(reloadToken)
    }

    private func newWidget() {
        editing = WidgetSpec(id: "", name: "",
                             view: [.init(text: "{{value}}", size: 24, weight: "bold")])
    }

    // MARK: - On desktop

    private var desktopPage: some View {
        Form {
            SwiftUI.Section {
                Toggle("Edit mode", isOn: editBinding)
            } footer: {
                Text("Every widget gets a toolbar and a resize corner on the desktop. Drag to move; widgets snap to each other and to an 8pt grid — hold ⌘ to place freely.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            SwiftUI.Section("Placed") {
                if Store.shared.placements.isEmpty {
                    Text("Nothing placed yet. Add something from the Gallery.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(Store.shared.placements) { placement in
                    row(for: placement)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func row(for placement: Placement) -> some View {
        HStack(spacing: 10) {
            Image(systemName: Catalog.kind(placement.kind)?.icon ?? "questionmark")
                .frame(width: 18).foregroundStyle(.tint)
            Text(Catalog.kind(placement.kind)?.name ?? placement.kind)
                .lineLimit(1)

            Spacer(minLength: 12)

            if NSScreen.screens.count > 1 {
                Picker("", selection: Binding(
                    get: { placement.screen },
                    set: { Store.shared.move(placement, toScreen: $0) })) {
                    ForEach(Array(NSScreen.screens.enumerated()), id: \.offset) { index, screen in
                        Text(screen.localizedName).tag(index)
                    }
                }
                .labelsHidden()
                .frame(width: 140)
            }

            sizeField(placement, axis: .horizontal)
            Text("×").foregroundStyle(.tertiary).frame(width: 12)
            sizeField(placement, axis: .vertical)

            scaleMenu(placement)

            // Only some widgets have options, but the button is always in the
            // layout — merely invisible and disabled otherwise. Reserving a
            // fixed-width gap instead never matched the button's real width, so
            // rows with a gear pushed their size fields out of line with the rest.
            let hasOptions = Catalog.configurable.contains(placement.kind)
            Button { Store.shared.configuring = placement } label: { Image(systemName: "gearshape") }
                .buttonStyle(.borderless)
                .opacity(hasOptions ? 1 : 0)
                .disabled(!hasOptions)
                .accessibilityHidden(!hasOptions)
                .help("Options")

            Button(role: .destructive) {
                Store.shared.remove(placement)
            } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
        }
    }

    /// Exact width and height, for when dragging the corner isn't precise enough.
    private func sizeField(_ placement: Placement, axis: Axis) -> some View {
        let fallback = Catalog.kind(placement.kind)?.size ?? CGSize(width: 200, height: 120)
        return TextField("", value: Binding(
            get: {
                axis == .horizontal
                    ? placement.width ?? fallback.width
                    : placement.height ?? fallback.height
            },
            set: { value in
                var resized = placement
                if axis == .horizontal { resized.width = max(90, value) }
                else { resized.height = max(60, value) }
                Store.shared.update(resized)
            }), format: .number)
            .textFieldStyle(.roundedBorder)
            .frame(width: 58)
            .monospacedDigit()
    }

    /// Text scale is separate from the frame: resizing reflows a widget, this
    /// makes what's inside it bigger. Presets rather than a slider, so a row
    /// stays a row.
    private func scaleMenu(_ placement: Placement) -> some View {
        Menu {
            Picker("", selection: Binding(
                get: { placement.textScale },
                set: { value in
                    var scaled = placement
                    scaled.scale = value == 1 ? nil : value
                    Store.shared.update(scaled)
                })) {
                ForEach([0.75, 0.9, 1.0, 1.15, 1.3, 1.5, 1.75], id: \.self) { value in
                    Text(value.formatted(.percent.precision(.fractionLength(0)))).tag(value)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Label("\(Int(placement.textScale * 100))%", systemImage: "textformat.size")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Scale the widget's text and icons")
    }

    // MARK: - Settings

    private var settingsPage: some View {
        Form {
            SwiftUI.Section("General") {
                Toggle("Open Myow at login", isOn: Binding(
                    get: { LoginItem.enabled },
                    set: { LoginItem.enabled = $0 }))
            }

            SwiftUI.Section {
                LabeledContent("Text contrast") {
                    HStack(spacing: 10) {
                        Slider(value: Binding(get: { Theme.shared.contrast },
                                              set: { Theme.shared.contrast = $0 }),
                               in: 0.55...1.0)
                            .frame(width: 220)
                        Text(Theme.shared.contrast.formatted(.percent.precision(.fractionLength(0))))
                            .monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            } header: {
                Text("Appearance")
            } footer: {
                Text("Raise this if the smaller grey labels are hard to read against your wallpaper.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            SwiftUI.Section {
                LabeledContent("Scheduler",
                               value: Scheduler.shared.running ? "Running" : "Suspended")
                LabeledContent("Wakeups", value: "\(Scheduler.shared.wakeups)")
                LabeledContent("Widgets", value: "\(Store.shared.placements.count)")
            } header: {
                Text("Performance")
            } footer: {
                Text(Scheduler.shared.running
                     ? "Every widget on the same cadence shares one wakeup."
                     : "The desktop is covered, locked or asleep — nothing is ticking.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if !Store.shared.placements.isEmpty {
                SwiftUI.Section {
                    ForEach(measurements) { row in
                        LabeledContent(row.name) {
                            Text("\(row.ticks) refreshes · \(row.averageMS, format: .number.precision(.fractionLength(2))) ms")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Time per refresh")
                } footer: {
                    // Being precise matters here: this is wall time around an
                    // async refresh, so a widget that fetches from the network
                    // spends nearly all of it waiting for a reply, not working.
                    Text("Elapsed time, not CPU. Widgets that fetch from the internet — Weather, GitHub — spend nearly all of it waiting for a reply.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private struct Measurement: Identifiable {
        let id: String, name: String
        let ticks: Int
        let averageMS: Double
    }

    private var measurements: [Measurement] {
        Store.shared.placements.map {
            Measurement(id: $0.id.uuidString,
                        name: Catalog.kind($0.kind)?.name ?? $0.kind,
                        ticks: Metrics.shared.rows[$0.id.uuidString]?.ticks ?? 0,
                        averageMS: Metrics.shared.averageMS($0.id.uuidString))
        }
    }
}
