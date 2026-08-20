import ServiceManagement
import SwiftUI

@main
struct MYOWApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // No `Window` scene on purpose. SwiftUI always opens one at launch, and
        // hiding it afterwards made the window flash on screen every time the app
        // started. The gallery is a plain NSWindow built on demand instead.
        MenuBarExtra("Myow", systemImage: "square.grid.2x2") {
            Button("Open Myow") { MainWindow.shared.show() }
            Toggle("Edit Widgets", isOn: Binding(
                get: { Store.shared.editing },
                set: { editing in
                    Store.shared.editing = editing
                    // Dragging widgets needs real clicks, so the app must be active.
                    if editing { NSApp.activate(ignoringOtherApps: true) }
                }))
            Toggle("Hide Widgets", isOn: Binding(
                get: { Store.shared.hidden },
                set: { Store.shared.hidden = $0 }))
            Divider()
            Button("Quit Myow") { NSApp.terminate(nil) }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windows: [DesktopWindow] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        replaceOlderInstances()
        Store.shared.load()
        rebuildWindows()

        // A login-item app shouldn't throw a window up every morning, so the
        // gallery is only opened on the very first launch. Every later start is
        // silent: no window is built at all, which is also why nothing flashes.
        if Store.shared.isFirstRun { MainWindow.shared.show() }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildWindows() }
        }
    }

    /// Closing the gallery must not quit the app — the widgets live on.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Clicking the Dock icon with no window open brings the gallery back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        MainWindow.shared.show()
        return false
    }

    /// Two copies means two sets of desktop panels stacked on each other and
    /// double the work. Newest wins, so re-running from Xcode behaves sanely.
    private func replaceOlderInstances() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let mine = ProcessInfo.processInfo.processIdentifier
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: id)
        where app.processIdentifier != mine {
            app.terminate()
        }
    }

    /// Called on launch and whenever displays are added, removed, or rearranged.
    ///
    /// Placements are reconciled *first*: unplugging a monitor renumbers the
    /// screens and can leave a widget positioned off the edge of a smaller one,
    /// so it gets pulled back into view before the panels are rebuilt around it.
    func rebuildWindows() {
        Store.shared.reconcile()
        windows.forEach { $0.close() }
        windows = NSScreen.screens.enumerated().map { DesktopWindow(screen: $1, index: $0) }
    }
}

/// The gallery window, built by hand and kept alive across closes.
///
/// Owning the window outright avoids two problems a SwiftUI `Window` scene has
/// in a menu-bar app: it insists on opening at launch (a visible flash before we
/// could hide it), and it destroys itself on close, leaving nothing to reopen.
@MainActor
final class MainWindow: NSObject, NSWindowDelegate {
    static let shared = MainWindow()

    private var window: NSWindow?

    func show() {
        NSApp.activate(ignoringOtherApps: true)

        if window == nil {
            let created = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 920, height: 620),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            created.title = "Myow"
            created.titlebarAppearsTransparent = false
            created.isReleasedWhenClosed = false
            created.contentView = NSHostingView(rootView: GalleryWindow())
            created.center()
            created.setFrameAutosaveName("MyowGallery")
            created.delegate = self
            window = created
        }
        window?.makeKeyAndOrderFront(nil)
    }

    func hide() { window?.orderOut(nil) }

    /// Closing the gallery hides it; the widgets carry on regardless.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }
}

/// Launch at login, via the modern SMAppService API.
@MainActor
enum LoginItem {
    static var enabled: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                newValue ? try SMAppService.mainApp.register()
                         : try SMAppService.mainApp.unregister()
            } catch {
                NSLog("Myow: could not change login item: \(error.localizedDescription)")
            }
        }
    }
}
