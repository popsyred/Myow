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
    private static let opacityKey = "myow.cardOpacity"
    private static let radiusKey = "myow.cornerRadius"

    /// Opacity used for secondary text. 1.0 is full-strength label colour.
    var contrast: Double {
        didSet { UserDefaults.standard.set(contrast, forKey: Self.key) }
    }

    /// How solid the card behind a widget is. Lower it to let more wallpaper
    /// through; raise it when a busy photo makes the text hard to read.
    var cardOpacity: Double {
        didSet { UserDefaults.standard.set(cardOpacity, forKey: Self.opacityKey) }
    }

    /// Corner radius of the card, so widgets can be matched to the rest of a
    /// desktop rather than fixed at one designer's taste.
    var radius: Double {
        didSet { UserDefaults.standard.set(radius, forKey: Self.radiusKey) }
    }

    private init() {
        let stored = UserDefaults.standard.double(forKey: Self.key)
        contrast = stored > 0 ? stored : 0.82
        let opacity = UserDefaults.standard.double(forKey: Self.opacityKey)
        cardOpacity = opacity > 0 ? opacity : 1
        let corner = UserDefaults.standard.double(forKey: Self.radiusKey)
        radius = corner > 0 ? corner : 18
    }

    static var secondary: Color { .primary.opacity(shared.contrast) }
    static var tertiary: Color { .primary.opacity(shared.contrast * 0.76) }
}
