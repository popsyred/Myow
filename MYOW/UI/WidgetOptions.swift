import SwiftUI
import UniformTypeIdentifiers

/// Per-widget settings for a placed widget — the photo folder, the weather
/// location, the note text.
///
/// Changes apply immediately: `Store.update` re-runs the widget's `configure`,
/// so picking a new folder swaps the photos without restarting anything.
struct WidgetOptions: View {
    @Environment(\.dismiss) private var dismiss
    @State private var placement: Placement
    /// Counted when the folder changes, not on every render.
    @State private var imageCount = 0

    init(placement: Placement) {
        _placement = State(initialValue: placement)
    }

    private var kindName: String {
        Catalog.kind(placement.kind)?.name ?? placement.kind
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("\(kindName) options").font(.title3.weight(.semibold))

            switch placement.kind {
            case "photo":   photo
            case "weather": weather
            case "note":    note
            case "countdown": countdown
            case "worldclock": worldClock
            case "github":  github
            default:
                Text("This widget has nothing to configure.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Done") {
                    Store.shared.update(placement)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 440, height: 340)
        .task { if placement.kind == "photo" { countImages() } }
    }

    // MARK: - Photo

    private var currentFolder: String {
        let stored = placement.options["folder"] ?? ""
        return stored.isEmpty
            ? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Pictures").path
            : stored
    }

    private var mode: String { placement.options["mode"] ?? "single" }

    @ViewBuilder private var photo: some View {
        Picker("", selection: Binding(
            get: { mode },
            set: { placement.options["mode"] = $0 })) {
            Text("One picture").tag("single")
            Text("Slideshow from a folder").tag("slideshow")
        }
        .labelsHidden()
        .pickerStyle(.radioGroup)

        if mode == "slideshow" {
            pathRow(title: "Folder", value: currentFolder) { chooseFolder() }
            HStack {
                Text("Change every").font(.system(size: 11)).foregroundStyle(.secondary)
                TextField("30", text: Binding(
                    get: { placement.options["interval"] ?? "30" },
                    set: { placement.options["interval"] = $0 }))
                    .textFieldStyle(.roundedBorder).frame(width: 60)
                Text("seconds").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Text("\(imageCount) image\(imageCount == 1 ? "" : "s") in this folder")
                .font(.system(size: 11))
                .foregroundStyle(imageCount == 0 ? .orange : .secondary)
        } else {
            pathRow(title: "Picture",
                    value: placement.options["file"] ?? "No picture chosen") { choosePicture() }
        }

        Text("The widget takes the shape of the image, so nothing gets cropped.")
            .font(.system(size: 11)).foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func pathRow(title: String, value: String,
                         action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            HStack {
                Text(value)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                    .background(.quinary, in: RoundedRectangle(cornerRadius: 6))
                Button("Choose…", action: action)
            }
        }
    }

    private func choosePicture() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.message = "Choose a picture"
        if panel.runModal() == .OK, let url = panel.url {
            placement.options["file"] = url.path
            placement.options["mode"] = "single"
        }
    }

    private func countImages() {
        let types: Set<String> = ["jpg", "jpeg", "png", "heic", "gif", "tiff", "webp"]
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: currentFolder),
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles])) ?? []
        imageCount = contents.filter { types.contains($0.pathExtension.lowercased()) }.count
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a folder of images for the photo frame"
        panel.directoryURL = URL(fileURLWithPath: currentFolder)
        if panel.runModal() == .OK, let url = panel.url {
            placement.options["folder"] = url.path
            countImages()
        }
    }

    // MARK: - Weather

    @ViewBuilder private var weather: some View {
        field("Place name", "Paris", key: "place")
        field("Latitude", "48.8566", key: "latitude")
        field("Longitude", "2.3522", key: "longitude")
        Text("Coordinates come from any map — right-click a spot in Apple Maps or Google Maps to copy them.")
            .font(.system(size: 11)).foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Countdown

    @ViewBuilder private var countdown: some View {
        field("Label", "Holiday", key: "label")
        HStack {
            Text("Date").font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: 90, alignment: .leading)
            DatePicker("", selection: Binding(
                get: { CountdownModel.parse(placement.options["date"] ?? "") ?? Date() },
                set: { placement.options["date"] = Self.iso.string(from: $0) }),
                displayedComponents: .date)
                .labelsHidden()
        }
        Text("Counts whole calendar days, so tomorrow reads 1 whatever the time.")
            .font(.system(size: 11)).foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private static let iso: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    // MARK: - World clock

    @ViewBuilder private var worldClock: some View {
        HStack {
            Text("City").font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: 90, alignment: .leading)
            Picker("", selection: Binding(
                get: { placement.options["zone"] ?? "Asia/Tokyo" },
                set: { placement.options["zone"] = $0 })) {
                ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { identifier in
                    Text(identifier.replacingOccurrences(of: "_", with: " ")).tag(identifier)
                }
            }
            .labelsHidden()
        }
        field("Label", "leave blank for the city name", key: "label")
    }

    // MARK: - GitHub

    @ViewBuilder private var github: some View {
        field("Username", "popsyred", key: "login")
        Text("Public profile data only — no token, no sign-in. Refreshes every 15 minutes.")
            .font(.system(size: 11)).foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Note

    @ViewBuilder private var note: some View {
        Text("Text").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        TextEditor(text: Binding(
            get: { placement.options["text"] ?? "" },
            set: { placement.options["text"] = $0 }))
            .font(.system(size: 12))
            .frame(height: 150)
            .padding(4)
            .background(.quinary, in: RoundedRectangle(cornerRadius: 6))
    }

    // MARK: - Bits

    private func field(_ title: String, _ placeholder: String, key: String) -> some View {
        HStack {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: 90, alignment: .leading)
            TextField(placeholder, text: Binding(
                get: { placement.options[key] ?? "" },
                set: { placement.options[key] = $0 }))
                .textFieldStyle(.roundedBorder)
        }
    }
}
