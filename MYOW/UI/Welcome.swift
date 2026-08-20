import SwiftUI

/// Three screens on the very first launch.
///
/// Dropping someone straight into a grid of fourteen cards doesn't explain the
/// one thing that is unusual here — that these widgets live *under* your
/// windows, on the wallpaper, and are arranged from a mode you have to turn on.
struct Welcome: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    private struct Page {
        let symbol: String
        let title: String
        let body: String
    }

    private static let pages = [
        Page(symbol: "macwindow.on.rectangle",
             title: "Widgets on your desktop",
             body: """
                   They sit on the wallpaper, under every window — the same place \
                   Apple's own desktop widgets live. Clicks pass straight through \
                   them to the desktop, and they step aside in Mission Control.
                   """),
        Page(symbol: "square.grid.2x2",
             title: "Add what you want",
             body: """
                   The Gallery is grouped by what widgets do, and each one tells \
                   you how often it updates before you add it. Add the same widget \
                   twice if you like — two clocks, three photos.
                   """),
        Page(symbol: "hand.draw",
             title: "Arrange them any time",
             body: """
                   Turn on Edit Widgets to drag them around and resize them; they \
                   snap to each other as you go. Myow lives in the menu bar, where \
                   you can also hide every widget at once.
                   """),
    ]

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            Image(systemName: Self.pages[page].symbol)
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(.tint)
                .frame(height: 70)

            Text(Self.pages[page].title)
                .font(.title2.weight(.semibold))
                .padding(.top, 18)

            Text(Self.pages[page].body)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 380)
                .padding(.top, 8)

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                ForEach(Self.pages.indices, id: \.self) { index in
                    Circle()
                        .fill(index == page ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.bottom, 18)

            HStack {
                Button("Skip") { dismiss() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                Spacer()
                if page > 0 {
                    Button("Back") { page -= 1 }
                }
                Button(page == Self.pages.count - 1 ? "Get started" : "Next") {
                    if page == Self.pages.count - 1 { dismiss() } else { page += 1 }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460, height: 380)
    }
}
