import SwiftUI

/// Create or edit your own widget kind, with a live preview.
///
/// Saves to a plain JSON file, so anything built here can be shared by sending
/// someone the file — and anything hand-written shows up here to edit.
struct WidgetBuilder: View {
    @Environment(\.dismiss) private var dismiss

    /// One long form asked for everything at once. Three short steps ask for
    /// one thing at a time, with the preview visible throughout.
    @State private var step = 0
    private static let steps = ["Name it", "Get the data", "Make it look right"]

    @State private var spec: WidgetSpec
    @State private var testValue = "—"
    @State private var testing = false
    @State private var problem: String?

    private let onSave: (WidgetSpec) -> Void
    private let isNew: Bool

    init(spec: WidgetSpec, onSave: @escaping (WidgetSpec) -> Void) {
        _spec = State(initialValue: spec)
        self.onSave = onSave
        self.isNew = spec.id.isEmpty
    }

    private enum SourceKind: String, CaseIterable, Identifiable {
        case none = "Nothing (static)"
        case http = "A web address"
        case shell = "A command"
        var id: String { rawValue }
    }

    private var sourceKind: SourceKind {
        switch spec.source?.type {
        case "http": .http
        case "shell": .shell
        default: .none
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Text(isNew ? "New Widget" : "Edit \(spec.name)")
                    .font(.title3.weight(.semibold))
                Spacer()
                Picker("", selection: $step) {
                    ForEach(Self.steps.indices, id: \.self) { i in
                        Text("\(i + 1). \(Self.steps[i])").tag(i)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 400)
            }
            .padding(16)

            Divider()

            HStack(alignment: .top, spacing: 0) {
                form.frame(width: 400)
                Divider()
                preview.frame(maxWidth: .infinity)
            }

            Divider()

            HStack {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 11)).foregroundStyle(.orange)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                if step > 0 {
                    Button("Back") { step -= 1 }
                }
                if step < Self.steps.count - 1 {
                    Button("Next") { step += 1 }
                        .buttonStyle(.borderedProminent)
                        .disabled(step == 0 && spec.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                // Saving stays available from any step once it has a name, so
                // this doesn't force anyone through all three.
                let named = !spec.name.trimmingCharacters(in: .whitespaces).isEmpty
                if step < Self.steps.count - 1 {
                    Button("Save") { save() }.disabled(!named)
                } else {
                    Button("Save") { save() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!named)
                }
            }
            .padding(16)
        }
        .frame(width: 860, height: 620)
    }

    // MARK: - Form

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                group("Basics", step: 0) {
                    labelled("Name") { TextField("GitHub Stars", text: $spec.name) }
                    labelled("Description") { TextField("What it shows", text: $spec.detail) }
                    labelled("Icon") {
                        HStack {
                            TextField("star", text: $spec.icon)
                            Image(systemName: spec.icon).frame(width: 18)
                        }
                    }
                    labelled("Size") {
                        HStack {
                            TextField("W", value: $spec.width, format: .number).frame(width: 60)
                            Text("×").foregroundStyle(.secondary)
                            TextField("H", value: $spec.height, format: .number).frame(width: 60)
                        }
                    }
                }

                group("Appearance", step: 2) {
                    labelled("Align") {
                        Picker("", selection: Binding(
                            get: { spec.align ?? "leading" },
                            set: { spec.align = $0 })) {
                            Image(systemName: "text.alignleft").tag("leading")
                            Image(systemName: "text.aligncenter").tag("center")
                            Image(systemName: "text.alignright").tag("trailing")
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 150)
                    }
                    labelled("Row gap") {
                        HStack {
                            Slider(value: Binding(get: { spec.spacing ?? 4 },
                                                  set: { spec.spacing = $0 }), in: 0...20)
                                .frame(width: 150)
                            Text("\(Int(spec.spacing ?? 4))")
                                .font(.system(size: 11)).monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    Toggle("No card behind it", isOn: Binding(
                        get: { spec.bare ?? false }, set: { spec.bare = $0 ? true : nil }))
                        .controlSize(.small)
                    Text("Draws straight onto the wallpaper, with no panel or padding.")
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                }

                group("Where the data comes from", step: 1) {
                    Picker("", selection: Binding(
                        get: { sourceKind },
                        set: { setSource($0) })) {
                        ForEach(SourceKind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.radioGroup)

                    if sourceKind == .http {
                        labelled("URL") {
                            TextField("https://api.example.com/thing",
                                      text: binding(\.url))
                        }
                        labelled("Value at") {
                            TextField("current.temperature_2m", text: binding(\.path))
                        }
                        Text("Dot path into the JSON response. Use numbers for lists: items.0.name")
                            .font(.system(size: 10)).foregroundStyle(.tertiary)
                        labelled("Headers") {
                            TextField("Authorization: Bearer …", text: headerText, axis: .vertical)
                                .lineLimit(1...4)
                        }
                        Text("One per line, as Name: value. This is where an API token goes — it is stored in the widget's JSON file in plain text.")
                            .font(.system(size: 10)).foregroundStyle(.tertiary)
                    }

                    if sourceKind == .shell {
                        labelled("Command") {
                            TextField("uptime | awk '{print $3}'", text: binding(\.command))
                        }
                        Label("Runs as you, with your permissions.",
                              systemImage: "exclamationmark.triangle")
                            .font(.system(size: 10)).foregroundStyle(.orange)
                    }

                    if sourceKind != .none {
                        labelled("Every") {
                            HStack {
                                TextField("300", value: $spec.refresh, format: .number)
                                    .frame(width: 70)
                                Text("seconds").foregroundStyle(.secondary)
                            }
                        }
                        HStack {
                            Button(testing ? "Testing…" : "Test now") { test() }
                                .disabled(testing)
                                .controlSize(.small)
                            Text(testValue).font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary).clamped()
                        }
                    }
                }

                group("Layout", step: 2) {
                    ForEach(spec.view.indices, id: \.self) { index in
                        rowEditor(index)
                    }
                    HStack {
                        Menu {
                            ForEach(NodeKind.allCases) { kind in
                                Button(kind.rawValue) { spec.view.append(blank(kind)) }
                            }
                        } label: { Label("Add row", systemImage: "plus") }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        Spacer()
                        Menu {
                            ForEach(Preset.allCases) { preset in
                                Button(preset.rawValue) { spec.view = preset.nodes }
                            }
                        } label: { Label("Start from…", systemImage: "wand.and.stars") }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                    }
                    .controlSize(.small)
                }
            }
            .padding(16)
            .textFieldStyle(.roundedBorder)
        }
    }

    private func rowEditor(_ index: Int) -> some View {
        let node = spec.view[index]
        let kind = nodeKind(node)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("", selection: Binding(
                    get: { kind },
                    set: { spec.view[index] = blank($0) })) {
                    ForEach(NodeKind.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .frame(width: 110)

                if kind == .text {
                    TextField("Text — {{value}} inserts the data",
                              text: Binding(get: { spec.view[index].text ?? "" },
                                            set: { spec.view[index].text = $0 }))
                }
                if kind == .symbol {
                    TextField("SF Symbol name",
                              text: Binding(get: { spec.view[index].symbol ?? "" },
                                            set: { spec.view[index].symbol = $0 }))
                }
                Button { move(index, by: -1) } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(.borderless).disabled(index == 0)
                Button { move(index, by: 1) } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(.borderless).disabled(index == spec.view.count - 1)
                Button(role: .destructive) {
                    spec.view.remove(at: index)
                } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
            }

            if kind == .text || kind == .symbol {
                HStack(spacing: 10) {
                    Text("Size").font(.system(size: 10)).foregroundStyle(.secondary)
                    TextField("13", value: Binding(get: { spec.view[index].size ?? 13 },
                                                   set: { spec.view[index].size = $0 }),
                              format: .number)
                        .frame(width: 50)
                    if kind == .text {
                        Toggle("Bold", isOn: Binding(
                            get: { spec.view[index].weight == "bold" },
                            set: { spec.view[index].weight = $0 ? "bold" : nil }))
                            .controlSize(.mini)
                    }
                    Spacer()
                }
            }

            if kind == .gauge {
                HStack(spacing: 10) {
                    Toggle("Fill from the data", isOn: Binding(
                        get: { spec.view[index].max != nil },
                        set: { spec.view[index].max = $0 ? 100 : nil }))
                        .controlSize(.mini)
                    if spec.view[index].max != nil {
                        Text("out of").font(.system(size: 10)).foregroundStyle(.secondary)
                        TextField("100", value: Binding(get: { spec.view[index].max ?? 100 },
                                                        set: { spec.view[index].max = $0 }),
                                  format: .number)
                            .frame(width: 60)
                    } else {
                        Slider(value: Binding(get: { spec.view[index].gauge ?? 0.5 },
                                              set: { spec.view[index].gauge = $0 }), in: 0...1)
                            .frame(width: 120)
                    }
                    Spacer()
                }
            }

            if kind != .divider && kind != .spacer {
                HStack(spacing: 10) {
                    colorPicker(index)
                    if kind != .gauge {
                        Text("Fade").font(.system(size: 10)).foregroundStyle(.secondary)
                        Slider(value: Binding(get: { spec.view[index].opacity ?? 1 },
                                              set: { spec.view[index].opacity = $0 == 1 ? nil : $0 }),
                               in: 0.2...1)
                            .frame(width: 90)
                    }
                    Spacer()
                }
            }
        }
        .padding(8)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Preview

    private var preview: some View {
        VStack(spacing: 10) {
            Text("Preview").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            CustomWidgetView(model: previewModel)
                .frame(width: spec.width, height: spec.height)
                .modifier(WidgetChrome(editing: false))
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    /// Inert: nothing starts until a model is handed to the Scheduler.
    private var previewModel: CustomModel {
        let model = CustomModel(spec: spec)
        model.value = testValue
        return model
    }

    // MARK: - Actions

    private func test() {
        testing = true
        Task {
            let model = CustomModel(spec: spec)
            await model.tick()
            testValue = model.value.isEmpty ? "(empty)" : model.value
            testing = false
        }
    }

    private func save() {
        var saved = spec
        saved.name = saved.name.trimmingCharacters(in: .whitespaces)
        if saved.id.isEmpty { saved.id = slug(saved.name) }
        guard !saved.id.isEmpty else { problem = "Give it a name first."; return }

        // Don't let a new widget quietly overwrite an existing one.
        if isNew, CustomWidget.specs().contains(where: { $0.id == saved.id }) {
            saved.id = "\(saved.id)-\(Int(Date().timeIntervalSince1970) % 10000)"
        }
        onSave(saved)
        dismiss()
    }

    private func slug(_ name: String) -> String {
        let allowed = name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        return String(allowed).split(separator: "-").joined(separator: "-")
    }

    private func setSource(_ kind: SourceKind) {
        switch kind {
        case .none:  spec.source = nil
        case .http:  spec.source = .init(type: "http", url: "", path: "", command: nil, headers: nil)
        case .shell: spec.source = .init(type: "shell", url: nil, path: nil, command: "", headers: nil)
        }
    }

    private func binding(_ key: WritableKeyPath<WidgetSpec.Source, String?>) -> Binding<String> {
        Binding(get: { spec.source?[keyPath: key] ?? "" },
                set: { spec.source?[keyPath: key] = $0 })
    }

    private func colorPicker(_ index: Int) -> some View {
        Menu {
            Picker("", selection: Binding(
                get: { spec.view[index].color ?? "primary" },
                set: { spec.view[index].color = $0 == "primary" ? nil : $0 })) {
                ForEach(Self.palette, id: \.self) { name in
                    Text(name.capitalized).tag(name)
                }
            }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(CustomWidgetView.color(spec.view[index].color) ?? .primary)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(.separator, lineWidth: 0.5))
                Text("Colour").font(.system(size: 10))
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private static let palette = ["primary", "secondary", "accent", "red", "orange",
                                  "yellow", "green", "blue", "purple", "pink", "white"]

    private func move(_ index: Int, by offset: Int) {
        let target = index + offset
        guard spec.view.indices.contains(target) else { return }
        spec.view.swapAt(index, target)
    }

    /// Headers are edited as text because that is how people already have them —
    /// pasted out of curl or an API's docs.
    private var headerText: Binding<String> {
        Binding(
            get: {
                (spec.source?.headers ?? [:])
                    .sorted { $0.key < $1.key }
                    .map { "\($0.key): \($0.value)" }
                    .joined(separator: "\n")
            },
            set: { text in
                var parsed: [String: String] = [:]
                for line in text.split(separator: "\n") {
                    let parts = line.split(separator: ":", maxSplits: 1)
                    guard parts.count == 2 else { continue }
                    let field = parts[0].trimmingCharacters(in: .whitespaces)
                    let content = parts[1].trimmingCharacters(in: .whitespaces)
                    if !field.isEmpty { parsed[field] = content }
                }
                spec.source?.headers = parsed.isEmpty ? nil : parsed
            })
    }

    /// Layouts worth starting from, so a blank widget isn't a blank page.
    private enum Preset: String, CaseIterable, Identifiable {
        case big = "A big number"
        case labelled = "Label above a number"
        case bar = "Number with a bar"
        case line = "Icon and one line"
        var id: String { rawValue }

        var nodes: [WidgetSpec.Node] {
            switch self {
            case .big:
                [.init(text: "{{value}}", size: 34, weight: "bold")]
            case .labelled:
                [.init(text: "LABEL", size: 10, opacity: 0.6),
                 .init(text: "{{value}}", size: 28, weight: "bold")]
            case .bar:
                [.init(text: "{{value}}", size: 22, weight: "bold"),
                 .init(gauge: 0.5, max: 100)]
            case .line:
                [.init(symbol: "bolt.fill", size: 20, color: "accent"),
                 .init(text: "{{value}}", size: 15, weight: "bold")]
            }
        }
    }

    // MARK: - Node kinds

    private enum NodeKind: String, CaseIterable, Identifiable {
        case text = "Text", symbol = "Icon", gauge = "Bar"
        case divider = "Divider", spacer = "Space"
        var id: String { rawValue }
    }

    private func nodeKind(_ node: WidgetSpec.Node) -> NodeKind {
        if node.divider == true { return .divider }
        if node.spacer == true { return .spacer }
        if node.symbol != nil { return .symbol }
        if node.gauge != nil { return .gauge }
        return .text
    }

    private func blank(_ kind: NodeKind) -> WidgetSpec.Node {
        switch kind {
        case .text:    .init(text: "Label", size: 13)
        case .symbol:  .init(symbol: "star", size: 18)
        case .gauge:   .init(gauge: 0.5)
        case .divider: .init(divider: true)
        case .spacer:  .init(spacer: true)
        }
    }

    // MARK: - Layout helpers

    private func group<Content: View>(_ title: String, step: Int? = nil,
                                      @ViewBuilder content: () -> Content) -> some View {
        Group {
            if step == nil || step == self.step {
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(.system(size: 12, weight: .semibold))
                    content()
                }
            }
        }
    }

    private func labelled<Content: View>(_ title: String,
                                         @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: 88, alignment: .leading)
            content()
        }
    }
}
