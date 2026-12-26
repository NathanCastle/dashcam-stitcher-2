import DashcamCore
import SwiftUI

/// One click for livelier colours.
struct EnhanceControl: View {
    let isCompact: Bool
    @Environment(EditorModel.self) private var editor

    var body: some View {
        let enhancement = (editor.draft ?? editor.project).enhancement
        StrengthControl(
            isCompact: isCompact, name: "Enhance", icon: "wand.and.sparkles", isOn: enhancement.isOn, strength: enhancement.strength,
            help: "Livelier colour and contrast, throughout the video (⇧⌘E)", strengthHelp: "How strongly to enhance",
            onToggle: editor.toggleEnhancement, onDrag: editor.dragEnhancement)
    }
}

/// One click to clean up noise. Only shown on devices that can.
struct SuperEnhanceControl: View {
    let isCompact: Bool
    @Environment(EditorModel.self) private var editor

    var body: some View {
        let toggle = Toggle("Super Enhance", systemImage: "sparkles", isOn: Binding(
            get: { editor.project.noiseReduction.isOn }, set: { _ in editor.toggleSuperEnhance() }))
        Group {
            if isCompact { toggle.labelStyle(.iconOnly) } else { toggle.labelStyle(.titleAndIcon) }
        }
        .help("Super Enhance: clean up grain and noise, throughout the video (\(Shortcut.superEnhance.symbols)). Slower to play and export.")
    }
}

/// One click to undo the bend of a wide lens.
struct StraightenControl: View {
    let isCompact: Bool
    @Environment(EditorModel.self) private var editor

    var body: some View {
        let straightening = (editor.draft ?? editor.project).straightening
        StrengthControl(
            isCompact: isCompact, name: "Straighten", icon: "grid", isOn: straightening.isOn, strength: straightening.strength,
            help: "Undo the lens’s fisheye bend, throughout the video (⇧⌘L)",
            strengthHelp: "How much to straighten. Less keeps more of the sides.",
            onToggle: editor.toggleStraightening, onDrag: editor.dragStraightening)
    }
}

/// A switch whose strength only appears once it's on.
private struct StrengthControl: View {
    /// Leaves out the name, which the tooltip still explains.
    let isCompact: Bool
    let name: String
    let icon: String
    let isOn: Bool
    let strength: Double
    let help: String
    let strengthHelp: String
    let onToggle: () -> Void
    let onDrag: (Double) -> Void
    @Environment(EditorModel.self) private var editor

    var body: some View {
        HStack(spacing: 8) {
            let toggle = Toggle(name, systemImage: icon, isOn: Binding(get: { isOn }, set: { _ in onToggle() }))
            Group {
                if isCompact { toggle.labelStyle(.iconOnly) } else { toggle.labelStyle(.titleAndIcon) }
            }
            .help(isCompact ? "\(name): \(help)" : help)
            if isOn {
                Slider(value: Binding(get: { strength }, set: { onDrag($0) }), in: 0...1) {
                    Text("\(name) Strength")
                } onEditingChanged: { isDragging in
                    if !isDragging { editor.keepDraft("\(name) Strength") }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: isCompact ? 40 : 70)
                .padding(.trailing, 8)
                .help(strengthHelp)
            }
        }
    }
}
