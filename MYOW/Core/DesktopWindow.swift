import SwiftUI

extension NSScreen {
    /// Stable hardware identifier, unlike this screen's index in `NSScreen.screens`.
    var myowDisplayID: String? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue
    }
}

/// Passes clicks through to the desktop everywhere except over widgets that
/// actually have controls.
///
/// This is what lets a play button work without turning on edit mode, while the
/// wallpaper stays clickable everywhere else.
/// `liveRects` are stored in AppKit's bottom-left coordinates, converted from
/// the top-left placement coordinates by the window. The view is deliberately
/// *not* flipped — overriding `isFlipped` on a window's content view changes the
/// geometry the hosting view lays out in.
final class ClickThroughView: NSView {
    var liveRects: [CGRect] = []

    override func hitTest(_ point: NSPoint) -> NSView? {
        if MainActor.assumeIsolated({ Store.shared.editing }) { return super.hitTest(point) }
        guard !liveRects.isEmpty else { return nil }
        let local = convert(point, from: superview)
        guard liveRects.contains(where: { $0.contains(local) }) else { return nil }
        return super.hitTest(point)
    }
}

/// One transparent panel per screen, pinned just above the desktop wallpaper.
///
/// One window per screen rather than one per widget: a single window-server
/// surface and a single SwiftUI render tree, so ten widgets cost about what one
/// costs. It also gives us one clean occlusion signal to gate the scheduler on.
final class DesktopWindow: NSPanel {
    private let index: Int
    private var container: ClickThroughView?
    /// Watches the pointer only while this screen holds a widget with controls.
    private var pointerMonitor: Any?

    init(screen: NSScreen, index: Int) {
        self.index = index
        super.init(contentRect: screen.frame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)

        // Just above the desktop icons, below every real window.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

        // `.transient` rather than `.stationary`: stationary means "unaffected by
        // Exposé", which left the widgets floating over Mission Control while the
        // desktop and Apple's own widgets slid away. Transient windows are hidden
        // by Exposé, which is the behaviour to match.
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenNone]

        // Transient panels can otherwise vanish whenever MYOW isn't the active
        // app — the widgets must stay put while you work in something else.
        hidesOnDeactivate = false

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false

        let view = ClickThroughView(frame: screen.frame)
        view.autoresizingMask = [.width, .height]
        let hosting = NSHostingView(rootView: DesktopCanvas(screen: index))
        hosting.frame = view.bounds
        hosting.autoresizingMask = [.width, .height]
        view.addSubview(hosting)
        container = view
        contentView = view
        // No setFrame here: the panel was created at `screen.frame` already, and
        // resizing while the hosting view is mid-layout triggers AppKit's
        // "layoutSubtreeIfNeeded on a view already being laid out" recursion.
        orderFrontRegardless()

        for name in [NSWindow.didChangeOcclusionStateNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(occlusionChanged), name: name, object: self)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(hiddenChanged), name: .myowHiddenChanged, object: nil)

        for name in [Notification.Name.myowEditingChanged, .myowLayoutChanged] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(refreshHitRegions), name: name, object: nil)
        }

        refreshHitRegions()
        if MainActor.assumeIsolated({ Store.shared.hidden }) { orderOut(nil) }
        // Deferred: reading occlusion here would drive SwiftUI updates from
        // inside the window's own initialisation.
        DispatchQueue.main.async { [weak self] in self?.occlusionChanged() }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// The single biggest power win in the app: while the desktop is covered —
    /// which is most of the working day — nothing ticks at all.
    @objc private func hiddenChanged() {
        MainActor.assumeIsolated {
            if Store.shared.hidden {
                orderOut(nil)
                // Ordering out doesn't always produce an occlusion change, and a
                // hidden widget must not keep ticking.
                Scheduler.shared.setVisible(false, for: ObjectIdentifier(self))
            } else {
                orderFrontRegardless()
                occlusionChanged()
            }
        }
    }

    @objc private func occlusionChanged() {
        guard !MainActor.assumeIsolated({ Store.shared.hidden }) else { return }
        let showing = occlusionState.contains(.visible)
        MainActor.assumeIsolated {
            Scheduler.shared.setVisible(showing, for: ObjectIdentifier(self))
        }
    }

    /// Rebuilding for a display change tears these down; a panel that no longer
    /// exists must stop counting as somewhere the user can see widgets.
    override func close() {
        MainActor.assumeIsolated {
            Scheduler.shared.setVisible(false, for: ObjectIdentifier(self))
            if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) }
            pointerMonitor = nil
        }
        NotificationCenter.default.removeObserver(self)
        super.close()
    }

    // MARK: - Letting the desktop through

    /// Follows the pointer so the panel is interactive *only* over a widget's
    /// controls.
    ///
    /// `hitTest` alone cannot do this. A window that does not set
    /// `ignoresMouseEvents` is in the event chain for its whole frame, and
    /// returning nil from `hitTest` simply discards the click — it is never
    /// forwarded to the desktop behind. So a single Now Playing widget made an
    /// entire screen's files and folders unclickable. The flag has to be off
    /// except in the moments it is genuinely needed.
    private func updatePointerMonitor() {
        let needed = !(container?.liveRects.isEmpty ?? true)
        if needed, pointerMonitor == nil {
            // Event-driven, not polling, and only installed while a widget on
            // this screen actually has controls.
            pointerMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.mouseMoved, .leftMouseDragged]
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.followPointer() }
            }
        } else if !needed, let pointerMonitor {
            NSEvent.removeMonitor(pointerMonitor)
            self.pointerMonitor = nil
        }
    }

    private func followPointer() {
        guard !Store.shared.editing else { return }
        guard let container, !container.liveRects.isEmpty else {
            if !ignoresMouseEvents { ignoresMouseEvents = true }
            return
        }

        // `mouseLocation` is global and bottom-left, the same convention the
        // window frame and `liveRects` already use.
        let pointer = NSEvent.mouseLocation
        let local = CGPoint(x: pointer.x - frame.minX, y: pointer.y - frame.minY)
        let overControls = frame.contains(pointer)
            && container.liveRects.contains { $0.contains(local) }

        if ignoresMouseEvents == overControls { ignoresMouseEvents = !overControls }
    }

    @objc private func refreshHitRegions() {
        MainActor.assumeIsolated {
            let height = contentView?.bounds.height ?? frame.height
            container?.liveRects = Store.shared.placements(onScreen: index).compactMap { placement in
                guard let kind = Catalog.kind(placement.kind), kind.interactive else { return nil }
                let padding = kind.bare ? 0 : WidgetChrome.padding * 2
                let size = placement.size(default: kind.size)
                let box = CGSize(width: size.width + padding, height: size.height + padding)
                // Placements are top-left; AppKit hit testing is bottom-left.
                return CGRect(x: placement.x, y: height - placement.y - box.height,
                              width: box.width, height: box.height)
            }
            // Edit mode wants the whole panel; otherwise it starts transparent
            // to the mouse and only opens up under an interactive widget.
            ignoresMouseEvents = !Store.shared.editing
            updatePointerMonitor()
            followPointer()
        }
    }
}

/// Everything placed on one screen, plus the edit-mode banner.
struct DesktopCanvas: View {
    let screen: Int

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Store.shared.placements(onScreen: screen)) { placement in
                WidgetHost(placement: placement)
            }
            if Store.shared.editing { banner }
        }
        .ignoresSafeArea()
    }

    /// Edit mode used to be invisible: the only clue was that widgets suddenly
    /// moved when dragged. This says what the mode does and how to leave it.
    private var banner: some View {
        VStack {
            HStack(spacing: 12) {
                Image(systemName: "hand.draw.fill").foregroundStyle(.tint)
                Text("Drag to move · corner to resize · hold ⌘ to ignore snapping")
                    .font(.system(size: 12))
                Button("Done") { Store.shared.editing = false }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.separator, lineWidth: 1))
            .shadow(color: .black.opacity(0.22), radius: 12, y: 4)
            .padding(.top, 48)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .transition(.opacity)
    }
}

/// Positions one widget, and in edit mode lets you move, resize and remove it.
///
/// Everything edit-related is layered *on top* of the widget rather than around
/// it, so turning edit mode on never changes where a widget sits.
struct WidgetHost: View {
    let placement: Placement

    @State private var moveBy: CGSize = .zero
    @State private var growBy: CGSize = .zero
    @State private var hovering = false
    /// The toolbar floats just above the widget, outside its frame — so it needs
    /// its own hover state, or it vanishes the moment you move up to click it.
    @State private var onToolbar = false
    @State private var dragging = false
    @State private var resizing = false

    private var kind: WidgetKind? { Catalog.kind(placement.kind) }
    private var baseSize: CGSize { placement.size(default: kind?.size ?? .zero) }
    private var editing: Bool { Store.shared.editing }
    /// Every widget shows its controls in edit mode, rather than revealing them
    /// on hover. Hidden-until-hovered is tidier, but it means the one thing edit
    /// mode is for is invisible until you happen to point at the right pixel —
    /// which is what made the mode hard to find your way around.
    private var active: Bool { editing }
    /// Hover only strengthens the outline, so it is clear which widget a drag
    /// will pick up when two of them touch.
    private var focused: Bool { editing && (hovering || onToolbar || dragging || resizing) }

    /// Resizing changes the frame the widget lays out in, so its contents
    /// reflow. It is not a zoom — nothing is scaled.
    private var liveSize: CGSize {
        CGSize(width: max(90, baseSize.width + growBy.width),
               height: max(60, baseSize.height + growBy.height))
    }

    var body: some View {
        if let kind, let model = Store.shared.model(for: placement) {
            let scale = placement.textScale
            kind.view(model)
                // Text scale, done as layout rather than as a zoom of the final
                // image: the widget is laid out in a frame divided by the scale
                // and drawn back up to full size, so at 1.3× the contents get a
                // smaller box, reflow into it, and every glyph lands 30% bigger.
                .frame(width: liveSize.width / scale, height: liveSize.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: liveSize.width, height: liveSize.height, alignment: .topLeading)
                .modifier(WidgetChrome(editing: editing, bare: kind.bare))
                .opacity(placement.opacity)
                .overlay { if editing { outline } }
                .overlay(alignment: .topLeading) { if active { toolbar } }
                .overlay(alignment: .bottomTrailing) { if active { resizeHandle } }
                .overlay(alignment: .bottom) { if dragging || resizing { readout } }
                .offset(x: placement.x + moveBy.width, y: placement.y + moveBy.height)
                .onHover { hovering = $0 }
                // Outside edit mode the gesture must not exist at all, or it
                // swallows clicks meant for a widget's own buttons.
                .gesture(moveGesture, including: editing ? .all : .subviews)
                .contextMenu { if editing { menu } }
                .animation(.easeOut(duration: 0.12), value: focused)
        }
    }

    // MARK: - Edit affordances

    private var outline: some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(Color.accentColor.opacity(focused ? 0.95 : 0.4),
                          style: StrokeStyle(lineWidth: focused ? 2 : 1,
                                             dash: focused ? [] : [4, 3]))
            .allowsHitTesting(false)
    }

    private var toolbar: some View {
        HStack(spacing: 2) {
            Text(kind?.name ?? placement.kind)
                .font(.system(size: 10, weight: .medium))
                .padding(.horizontal, 7)
            Divider().frame(height: 12)
            if Catalog.configurable.contains(placement.kind) {
                button("gearshape", help: "Options") {
                    Store.shared.configuring = placement
                    MainWindow.shared.show()
                }
            }
            button("arrow.counterclockwise", help: "Reset size") { resetSize() }
            button("trash", help: "Remove", destructive: true) {
                Store.shared.remove(placement)
            }
        }
        .frame(height: 22)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.2), radius: 5, y: 2)
        .offset(x: -4, y: -27)
        .onHover { onToolbar = $0 }
        .transition(.opacity)
    }

    private func button(_ symbol: String, help: String,
                        destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(destructive ? Color.red : Color.primary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    /// Live numbers while dragging — guessing at pixel positions is the least
    /// intuitive part of arranging a desktop by hand.
    private var readout: some View {
        Text(resizing
             ? "\(Int(liveSize.width)) × \(Int(liveSize.height))"
             : "\(Int(placement.x + moveBy.width)), \(Int(placement.y + moveBy.height))")
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
            .offset(y: 20)
            .allowsHitTesting(false)
    }

    private var resizeHandle: some View {
        Image(systemName: "arrow.down.right")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(Color.accentColor, in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
            .offset(x: 7, y: 7)
            .gesture(
                DragGesture()
                    .onChanged {
                        resizing = true
                        growBy = $0.translation
                    }
                    .onEnded { value in
                        var resized = placement
                        resized.width = Self.snap(max(90, baseSize.width + value.translation.width))
                        resized.height = Self.snap(max(60, baseSize.height + value.translation.height))
                        growBy = .zero
                        resizing = false
                        Store.shared.update(resized)
                    })
    }

    private var moveGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                guard Store.shared.editing else { return }
                dragging = true
                moveBy = value.translation
            }
            .onEnded { value in
                guard Store.shared.editing else { return }
                var moved = placement
                moved.x = Self.snap(max(0, placement.x + value.translation.width),
                                    to: guides(\.x))
                moved.y = Self.snap(max(0, placement.y + value.translation.height),
                                    to: guides(\.y))
                moveBy = .zero
                dragging = false
                Store.shared.update(moved)
            }
    }

    private func resetSize() {
        var reset = placement
        reset.width = nil
        reset.height = nil
        reset.scale = nil
        Store.shared.update(reset)
    }

    // MARK: - Snapping

    /// The left (or top) edges of the other widgets on this screen, so widgets
    /// line up with each other instead of landing a few pixels off.
    private func guides(_ axis: KeyPath<Placement, Double>) -> [Double] {
        Store.shared.placements(onScreen: placement.screen)
            .filter { $0.id != placement.id }
            .map { $0[keyPath: axis] }
    }

    /// Snaps to a nearby widget edge, else to an 8pt grid. Holding Command
    /// places freely, the same escape hatch every layout tool has.
    private static func snap(_ value: Double, to guides: [Double] = []) -> Double {
        if NSEvent.modifierFlags.contains(.command) { return value.rounded() }
        if let near = guides.min(by: { abs($0 - value) < abs($1 - value) }),
           abs(near - value) <= 8 {
            return near
        }
        return (value / 8).rounded() * 8
    }

    @ViewBuilder private var menu: some View {
        Button("Reset size and scale") { resetSize() }
        Divider()
        Button("Remove", role: .destructive) { Store.shared.remove(placement) }
    }
}
