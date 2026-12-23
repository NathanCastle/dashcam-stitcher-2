import DashcamCore
import SwiftUI

/// One click for livelier colours. The strength only appears once it's on.
struct EnhanceControl: View {
    @Environment(EditorModel.self) private var editor

    var body: some View {
        let enhancement = (editor.draft ?? editor.project).enhancement
        HStack(spacing: 8) {
            Toggle("Enhance", systemImage: "wand.and.sparkles", isOn: Binding(
                get: { enhancement.isOn }, set: { _ in editor.toggleEnhancement() }))
                .labelStyle(.titleAndIcon)
                .help("Livelier colour and contrast, throughout the video (⇧⌘E)")
            if enhancement.isOn {
                Slider(
                    value: Binding(get: { enhancement.strength }, set: { editor.dragEnhancement(to: $0) }), in: 0...1
                ) {
                    Text("Enhance Strength")
                } onEditingChanged: { isDragging in
                    if !isDragging { editor.keepDraft("Enhance Strength") }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 70)
                .padding(.trailing, 8)
                .help("How strongly to enhance")
            }
        }
    }
}
