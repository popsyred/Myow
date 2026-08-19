import SwiftUI

/// Text colours for widgets, with a contrast the user can raise.
///
/// `.secondary` and `.tertiary` are tuned for opaque app windows. Over a
/// translucent card sitting on a bright wallpaper they wash out to an
/// unreadable grey, which is exactly what happened here. These are explicit
/// opacities on the primary label colour instead: still adaptive to light and
/// dark, but legible — and adjustable in Settings if a wallpaper fights them.
@Observable
@MainActor
final class Theme {
    static let shared = Theme()

    private static let key = "myow.textContrast"

    /// Opacity used for secondary text. 1.0 is full-strength label colour.
    var contrast: Double {
        didSet { UserDefaults.standard.set(contrast, forKey: Self.key) }
    }

    private init() {
        let stored = UserDefaults.standard.double(forKey: Self.key)
        contrast = stored > 0 ? stored : 0.82
    }

    static var secondary: Color { .primary.opacity(shared.contrast) }
    static var tertiary: Color { .primary.opacity(shared.contrast * 0.76) }
}
