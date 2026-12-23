import DashcamCore
import SwiftUI

/// Controls for the segment under the playhead.
struct SegmentBar: View {
    @Binding var zoom: Double
    @Environment(EditorModel.self) private var editor

    var body: some View {
        let settings = editor.currentSegment?.settings ?? SegmentSettings()
        HStack(spacing: 14) {
            // Drops to icons when the titles don't fit.
            ViewThatFits(in: .horizontal) {
                editButtons(settings)
                editButtons(settings).labelStyle(.iconOnly)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            layout(settings).disabled(settings.isHidden)

            HStack(spacing: 14) {
                Picker("Sound", selection: Binding(
                    get: { settings.audio }, set: { audio in editor.updateSettings("Change Sound") { $0.audio = audio } })
                ) {
                    ForEach(cameras, id: \.self) { camera in
                        Label(cameras.count == 1 ? "Sound On" : "Sound from \(camera.rawValue)", systemImage: "speaker.wave.2")
                            .tag(AudioChoice.camera(camera))
                    }
                    Label("Muted", systemImage: "speaker.slash").tag(AudioChoice.muted)
                }
                .labelsHidden()
                .fixedSize()
                .disabled(settings.isHidden)

                ViewThatFits(in: .horizontal) {
                    applyButton
                    applyButton.labelStyle(.iconOnly)
                }

                Slider(value: $zoom, in: 0...1) {
                    Text("Zoom")
                } minimumValueLabel: {
                    Image(systemName: "minus.magnifyingglass")
                } maximumValueLabel: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(minWidth: 70, maxWidth: 130)
                .help("Zoom the timeline")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var cameras: [Camera] { editor.plan.cameras }

    private var applyButton: some View {
        Button("Apply to Rest", systemImage: "arrow.right.to.line") { editor.applySettingsToLater() }
            .fixedSize()
            .disabled(!editor.canApplySettingsToLater)
            .help("Use this segment’s cameras, mini view and sound for every segment after it")
    }

    private func editButtons(_ settings: SegmentSettings) -> some View {
        HStack(spacing: 6) {
            Button("Split", systemImage: "scissors") { editor.split() }
                .disabled(!editor.canSplit)
                .help("Split at the playhead (⌘B)")
            Button("Merge", systemImage: "arrow.right.and.line.vertical.and.arrow.left") { editor.merge() }
                .disabled(!editor.canMerge)
                .help("Remove the split nearest the playhead, keeping this segment’s settings (⌘J)")
            Button("Duplicate", systemImage: "plus.square.on.square") { editor.duplicate() }
                .help("Play this footage again, with its own settings (⌘D)")
            Button(settings.isHidden ? "Show" : "Hide", systemImage: settings.isHidden ? "eye" : "eye.slash") {
                editor.updateSettings(settings.isHidden ? "Show" : "Hide") { $0.isHidden.toggle() }
            }
            .help(settings.isHidden ? "Put this segment back in the video" : "Leave this segment out of the video")
            Menu("Add", systemImage: "plus.viewfinder") { AnnotationButtons() }
                .fixedSize()
                .disabled(settings.isHidden)
                .help("Add text, a blur or a block to this segment")
            Button("Delete", systemImage: "trash") { editor.deleteSegment() }
                .labelStyle(.iconOnly)
                .disabled(editor.project.segments.count < 2)
                .help("Remove this segment from the timeline (⌫)")
        }
    }

    /// Two cameras have few enough layouts to show them all. More get a menu each for the big and mini pictures.
    @ViewBuilder
    private func layout(_ settings: SegmentSettings) -> some View {
        let mini = settings.showsMini ? settings.miniCamera(from: cameras) : nil
        if cameras.count == 2 {
            HStack(spacing: 4) {
                ForEach(LayoutChoice.all(for: cameras), id: \.self) { choice in
                    let isSelected = choice == LayoutChoice(fullscreen: settings.fullscreen, mini: mini)
                    Button { setLayout(choice) } label: { LayoutIcon(choice: choice, isSelected: isSelected) }
                        .buttonStyle(.plain)
                        .help(choice.name)
                        .accessibilityLabel(choice.name)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        } else if cameras.count > 2 {
            HStack(spacing: 8) {
                Picker("Main picture", selection: Binding(
                    get: { settings.fullscreen },
                    set: { setLayout(LayoutChoice(fullscreen: $0, mini: mini == $0 ? settings.fullscreen : mini)) })
                ) {
                    ForEach(cameras, id: \.self) { Text($0.name).tag($0) }
                }
                .help("The camera that fills the frame")
                Picker("Mini view", selection: Binding(
                    get: { mini }, set: { setLayout(LayoutChoice(fullscreen: settings.fullscreen, mini: $0)) })
                ) {
                    Text("No Mini View").tag(Camera?.none)
                    ForEach(cameras.filter { $0 != settings.fullscreen }, id: \.self) {
                        Text("Mini \($0.rawValue)").tag(Camera?.some($0))
                    }
                }
                .help("The camera in the mini view")
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private func setLayout(_ choice: LayoutChoice) {
        editor.updateSettings("Change Layout") {
            $0.fullscreen = choice.fullscreen
            $0.showsMini = choice.mini != nil
            if let mini = choice.mini { $0.miniCamera = mini }
        }
    }
}

struct AnnotationButtons: View {
    @Environment(EditorModel.self) private var editor

    var body: some View {
        Button("Text", systemImage: "textformat") { editor.addAnnotation(.text("Text")) }
        Button("Blur", systemImage: "drop.halffull") { editor.addAnnotation(.blur) }
        Button("Block", systemImage: "rectangle.fill") { editor.addAnnotation(.block) }
    }
}

private struct LayoutChoice: Hashable {
    let fullscreen: Camera
    let mini: Camera?

    /// Each camera alone, then each with the other as the mini view.
    static func all(for cameras: [Camera]) -> [Self] {
        cameras.map { Self(fullscreen: $0, mini: nil) }
            + cameras.flatMap { main in cameras.filter { $0 != main }.map { Self(fullscreen: main, mini: $0) } }
    }

    var name: String {
        mini.map { "\(fullscreen.name) with mini \($0.rawValue)" } ?? fullscreen.name
    }
}

/// A tiny picture of the layout.
private struct LayoutIcon: View {
    let choice: LayoutChoice
    let isSelected: Bool

    var body: some View {
        let style = isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)
        ZStack(alignment: .bottomTrailing) {
            Text(choice.fullscreen.rawValue.prefix(1))
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .offset(x: choice.mini != nil ? -7 : 0)
            if let mini = choice.mini {
                Text(mini.rawValue.prefix(1))
                    .font(.system(size: 8, weight: .bold, design: .rounded))
                    .frame(width: 15, height: 11)
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(style, lineWidth: 1))
                    .padding(3)
            }
        }
        .foregroundStyle(style)
        .frame(width: 44, height: 26)
        .background(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 5))
        .contentShape(.rect)
    }
}
