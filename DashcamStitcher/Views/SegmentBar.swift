import DashcamCore
import SwiftUI

/// Controls for the segment under the playhead.
struct SegmentBar: View {
    @Binding var zoom: Double
    @Environment(EditorModel.self) private var editor

    var body: some View {
        let settings = editor.currentSegment?.settings ?? SegmentSettings()
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                Button("Split", systemImage: "scissors") { editor.split() }
                    .disabled(!editor.canSplit)
                    .help("Split at the playhead (⌘B)")
                Button("Duplicate", systemImage: "plus.square.on.square") { editor.duplicate() }
                    .help("Play this footage again, with its own settings (⌘D)")
                Button(settings.isHidden ? "Show" : "Hide", systemImage: settings.isHidden ? "eye" : "eye.slash") {
                    editor.updateSettings(settings.isHidden ? "Show" : "Hide") { $0.isHidden.toggle() }
                }
                .help(settings.isHidden ? "Put this segment back in the video" : "Leave this segment out of the video")
                Button("Delete", systemImage: "trash") { editor.deleteSegment() }
                    .labelStyle(.iconOnly)
                    .disabled(editor.project.segments.count < 2)
                    .help("Remove this segment from the timeline (⌫)")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                ForEach(LayoutChoice.all, id: \.self) { choice in
                    Button {
                        editor.updateSettings("Change Layout") {
                            $0.fullscreen = choice.fullscreen
                            $0.showsMini = choice.showsMini
                        }
                    } label: {
                        LayoutIcon(choice: choice, isSelected: choice.matches(settings))
                    }
                    .buttonStyle(.plain)
                    .help(choice.name)
                    .accessibilityLabel(choice.name)
                    .accessibilityAddTraits(choice.matches(settings) ? .isSelected : [])
                }
            }
            .disabled(settings.isHidden)

            HStack(spacing: 14) {
                Picker("Sound", selection: Binding(
                    get: { settings.audio }, set: { audio in editor.updateSettings("Change Sound") { $0.audio = audio } })
                ) {
                    Label("Sound from A", systemImage: "speaker.wave.2").tag(AudioChoice.cameraA)
                    Label("Sound from B", systemImage: "speaker.wave.2").tag(AudioChoice.cameraB)
                    Label("Muted", systemImage: "speaker.slash").tag(AudioChoice.muted)
                }
                .labelsHidden()
                .fixedSize()
                .disabled(settings.isHidden)

                Slider(value: $zoom, in: 0...1) {
                    Text("Zoom")
                } minimumValueLabel: {
                    Image(systemName: "minus.magnifyingglass")
                } maximumValueLabel: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 130)
                .help("Zoom the timeline")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

private struct LayoutChoice: Hashable {
    let fullscreen: Camera
    let showsMini: Bool

    static let all = [false, true].flatMap { mini in Camera.allCases.map { Self(fullscreen: $0, showsMini: mini) } }

    var name: String {
        showsMini
            ? "Camera \(fullscreen.rawValue) with mini \(fullscreen.opposite.rawValue)"
            : "Camera \(fullscreen.rawValue)"
    }

    func matches(_ settings: SegmentSettings) -> Bool {
        fullscreen == settings.fullscreen && showsMini == settings.showsMini
    }
}

/// A tiny picture of the layout.
private struct LayoutIcon: View {
    let choice: LayoutChoice
    let isSelected: Bool

    var body: some View {
        let style = isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)
        ZStack(alignment: .bottomTrailing) {
            Text(choice.fullscreen.rawValue)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .offset(x: choice.showsMini ? -7 : 0)
            if choice.showsMini {
                Text(choice.fullscreen.opposite.rawValue)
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
