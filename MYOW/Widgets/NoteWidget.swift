import SwiftUI

/// A sticky note. Interactive, so it only accepts typing in edit mode —
/// otherwise the desktop stays click-through.
@Observable
@MainActor
final class NoteModel: WidgetModel, Configurable {
    var text = ""

    override var refresh: Refresh { .never }

    private var placement: Placement?

    func configure(_ placement: Placement) {
        self.placement = placement
        // Only assign when it actually differs, or saving would bounce straight
        // back through configure and loop.
        let stored = placement.options["text"] ?? ""
        if stored != text { text = stored }
    }

    func save() {
        guard var placement else { return }
        placement.options["text"] = text
        Store.shared.update(placement)
        self.placement = placement
    }
}

enum NoteWidget {
    static let kind = WidgetKind.of(
        "note", "Note", icon: "note.text",
        detail: "A sticky note. Type in edit mode.",
        cadence: "Only when you type", category: "Info",
        size: CGSize(width: 220, height: 150),
        interactive: true,
        model: { NoteModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 6) {
            Caption(text: "Note")
            if Store.shared.editing {
                TextEditor(text: Bindable(model).text)
                    .font(.system(size: 12))
                    .scrollContentBackground(.hidden)
                    .onChange(of: model.text) { model.save() }
            } else {
                Text(model.text.isEmpty ? "Enter edit mode to type…" : model.text)
                    .font(.system(size: 12))
                    .foregroundStyle(model.text.isEmpty ? Theme.secondary : Color.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
}
