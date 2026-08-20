import SwiftUI

/// A picture on the desktop.
///
/// One image by default — pick a file and it just sits there, costing nothing.
/// Switch it to slideshow and it rotates through a folder, watched with FSEvents
/// so anything you drop in joins the rotation.
///
/// Images are downsampled at decode time, so a 6000px JPEG never becomes a
/// 6000px bitmap in memory to fill a 260pt frame.
@Observable
@MainActor
final class PhotoModel: WidgetModel, Configurable {
    var image: NSImage?
    var status = "Choose a picture in options"

    /// "single" or "slideshow".
    private(set) var mode = "single"

    private var file: URL?
    private var folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Pictures")
    private var interval = 30
    private var files: [URL] = []
    private var index = 0
    private var watcher: FolderWatcher?
    private var placement: Placement?
    private var started = false

    /// Single mode never ticks at all; slideshow ticks only to advance.
    override var refresh: Refresh {
        mode == "slideshow" ? .seconds(interval) : .never
    }

    func configure(_ placement: Placement) {
        self.placement = placement

        let newMode = placement.options["mode"] ?? "single"
        let newFile = placement.options["file"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        let newFolder = placement.options["folder"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        let newInterval = Int(placement.options["interval"] ?? "") ?? 30

        let modeChanged = newMode != mode
        let sourceChanged = newFile != file || newFolder != folder || newInterval != interval

        mode = newMode
        file = newFile
        folder = newFolder
        interval = max(5, newInterval)

        guard started, modeChanged || sourceChanged else { return }
        // The cadence depends on the mode, so the scheduler needs to know.
        if modeChanged { Scheduler.shared.reschedule(self) }
        begin()
    }

    override func start() {
        started = true
        begin()
    }

    override func stop() {
        watcher?.cancel()
        watcher = nil
        started = false
    }

    override func tick() async {
        guard mode == "slideshow", !files.isEmpty else { return }
        index = (index + 1) % files.count
        await load(files[index])
    }

    // MARK: - Sources

    private func begin() {
        watcher?.cancel()
        watcher = nil
        image = nil
        index = 0

        if mode == "slideshow" {
            rescan()
            // Anything dropped into the folder joins the rotation — no polling.
            watcher = FolderWatcher(paths: [folder.path], latency: 2) { [weak self] in
                MainActor.assumeIsolated { self?.rescan() }
            }
        } else if let file {
            files = [file]
            status = """
                     Can't read \(file.lastPathComponent).
                     Pick it again with Choose…, or allow Myow in \
                     Privacy & Security → Files and Folders.
                     """
            Task { await load(file) }
        } else {
            files = []
            status = "Choose a picture in options"
        }
    }

    private func rescan() {
        let types: Set<String> = ["jpg", "jpeg", "png", "heic", "gif", "tiff", "webp", "bmp"]
        let found = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        files = found
            .filter { types.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        status = files.isEmpty ? "No images in \(folder.lastPathComponent)" : ""
        if index >= files.count { index = 0 }
        if image == nil, let first = files.first {
            Task { await load(first) }
        }
    }

    private func load(_ url: URL) async {
        let decoded = await Task.detached(priority: .utility) {
            Self.downsample(url, maxPixels: 900)
        }.value
        guard let decoded else { return }
        image = decoded
        status = ""
        adoptAspectRatio(of: decoded)
    }

    /// Reshape the widget to the picture rather than cropping the picture to the
    /// widget. Width is whatever the user chose; height follows the image.
    private func adoptAspectRatio(of image: NSImage) {
        guard var placement, image.size.width > 0, image.size.height > 0 else { return }
        let design = PhotoWidget.kind.size
        let width = placement.width ?? design.width
        let ideal = (width * image.size.height / image.size.width).rounded()
        guard ideal.isFinite, ideal > 40,
              abs((placement.height ?? design.height) - ideal) > 1 else { return }

        placement.height = ideal
        self.placement = placement
        // A slideshow changes shape with every picture; persisting each one would
        // rewrite the layout file on a timer for no benefit. Keep it in memory
        // there and only write it out for a fixed single picture.
        Store.shared.update(placement, persist: mode != "slideshow")
    }

    /// Decoded images, so a slideshow looping over a folder decodes each file
    /// once instead of on every pass. Bounded by count and by total pixels so a
    /// folder of 4K photos can't grow this without limit.
    nonisolated(unsafe) private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 24
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    /// Decode straight to the size we'll actually draw.
    ///
    /// Reads the bytes first rather than handing Image I/O the URL: in protected
    /// locations like Downloads or Desktop, `CGImageSourceCreateWithURL` just
    /// returns nil, while reading the file makes macOS surface its Files and
    /// Folders prompt so the user can actually grant access.
    nonisolated private static func downsample(_ url: URL, maxPixels: CGFloat) -> NSImage? {
        let stamp = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)|\(Int(maxPixels))|\(Int(stamp))" as NSString
        if let hit = cache.object(forKey: key) { return hit }

        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        let image = NSImage(cgImage: cgImage,
                            size: NSSize(width: cgImage.width, height: cgImage.height))
        cache.setObject(image, forKey: key, cost: cgImage.width * cgImage.height * 4)
        return image
    }
}

enum PhotoWidget {
    static let kind = WidgetKind.of(
        "photo", "Picture", icon: "photo",
        detail: "One picture, or a slideshow from a folder. The widget takes the shape of the image.",
        cadence: "Only when you change it", category: "Media",
        size: CGSize(width: 260, height: 180),
        bare: true,
        model: { PhotoModel() }
    ) { model in
        ZStack {
            if let image = model.image {
                // The frame already matches the image ratio, so fill leaves no
                // letterboxing and crops nothing — the picture is the widget.
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
                    .id(image)
            } else {
                // Only the empty state gets a backdrop; without one the text
                // would float on the wallpaper unreadably.
                VStack(spacing: 6) {
                    Image(systemName: "photo.on.rectangle.angled").font(.system(size: 22))
                    Text(model.status)
                        .font(.system(size: 10))
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(Theme.secondary)
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.ultraThinMaterial)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.6), value: model.image)
    }
}
