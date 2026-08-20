import SwiftUI

/// The card a widget sits in.
///
/// The edge is a gradient stroke rather than a flat one — brighter along the top
/// where light would fall, fading down the sides. That single detail is what
/// stops a translucent rectangle reading as a flat grey box, and it's how macOS
/// draws its own glass surfaces.
///
/// `bare` widgets skip the padding and the material entirely, so a picture
/// reaches every edge of its frame. They keep a faint edge so the image still
/// has a defined boundary against the wallpaper, and the dashed outline while
/// editing so there's something to grab.
///
/// `.regularMaterial` rather than `.ultraThinMaterial`: the thinner one lets a
/// light wallpaper through and washes out the text on top of it. Same cost to
/// draw, far more readable on any background. One small material rect per widget
/// is cheap; a full-screen blur would not be.
struct WidgetChrome: ViewModifier {
    /// Also used to work out which screen regions accept clicks.
    static let padding: CGFloat = 14

    let editing: Bool
    var bare: Bool = false

    private var radius: CGFloat {
        let base = Theme.shared.radius
        return bare ? base * 0.72 : base
    }
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    /// Light along the top edge, falling away down the sides.
    private var rim: LinearGradient {
        LinearGradient(
            colors: bare
                ? [.white.opacity(0.28), .white.opacity(0.04)]
                : [.white.opacity(0.30), .white.opacity(0.07)],
            startPoint: .top, endPoint: .bottom)
    }

    func body(content: Content) -> some View {
        Group {
            if bare {
                content.clipShape(shape)
            } else {
                content
                    .padding(Self.padding)
                    // The material still does the blurring; the opacity only
                    // decides how much wallpaper comes through it.
                    .background(.regularMaterial.opacity(Theme.shared.cardOpacity), in: shape)
            }
        }
        .overlay {
            if editing {
                shape.strokeBorder(Color.accentColor,
                                   style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            } else {
                shape.strokeBorder(rim, lineWidth: 1)
            }
        }
        // Two shadows: a tight one to seat the card, a wide soft one for depth.
        .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
        .shadow(color: .black.opacity(0.20), radius: 18, y: 8)
    }
}

/// The small uppercase label at the top of most widgets.
struct Caption: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Theme.secondary)
            .textCase(.uppercase)
            .kerning(0.7)
    }
}

extension View {
    /// Keeps long strings from blowing up a fixed-size widget.
    func clamped() -> some View {
        self.lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.8)
    }
}
