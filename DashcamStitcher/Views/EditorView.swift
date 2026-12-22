import DashcamCore
import SwiftUI
import UniformTypeIdentifiers

struct EditorView: View {
    @Environment(EditorModel.self) private var editor
    @State private var isAddingFootage = false
    @State private var isConfirmingStartOver = false
    @State private var zoom = 0.0

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if let root = editor.missingRoots.first {
                    MissingFootageView(root: root, startOver: { isConfirmingStartOver = true })
                } else {
                    PreviewView()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            TransportView().padding(.vertical, 10)
            Divider()
            SegmentBar(zoom: $zoom)
            TimelineView(zoom: $zoom)
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button("Add Footage", systemImage: "plus") { isAddingFootage = true }
                    .help("Add more footage")
                Button("Start Over", systemImage: "trash") { isConfirmingStartOver = true }
                    .help("Clear the timeline and choose new footage")
            }
            ToolbarItem(placement: .primaryAction) {
                Toggle("Blur Stamp", systemImage: "mappin.slash", isOn: Binding(
                    get: { editor.project.stampBlur.isOn }, set: { _ in editor.toggleStampBlur() }))
                    .labelStyle(.titleAndIcon)
                    .help("Blur the time, location and logo from the dashcam, throughout the video")
            }
            ToolbarItem(placement: .primaryAction) { ExportButton() }
        }
        .sheet(isPresented: $isAddingFootage) {
            ImportView(onDone: { isAddingFootage = false })
                #if os(macOS)
                .frame(width: 680, height: 520)
                #endif
        }
        .confirmationDialog("Start over with new footage?", isPresented: $isConfirmingStartOver) {
            Button("Start Over", role: .destructive) { editor.startOver() }
        } message: {
            Text("This clears your edits. Your original footage isn’t changed.")
        }
    }
}

private struct TransportView: View {
    @Environment(EditorModel.self) private var editor

    var body: some View {
        HStack {
            Group {
                if let notice = editor.notice {
                    Text(notice)
                } else if let clock = editor.project.cameraClock(at: editor.playhead) {
                    Text("\(CameraTime.day(clock)), \(CameraTime.time(clock, seconds: true))")
                }
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 18) {
                Button("Previous Edit", systemImage: "backward.end.fill") { editor.jump(forward: false) }
                Button(editor.isPlaying ? "Pause" : "Play", systemImage: editor.isPlaying ? "pause.fill" : "play.fill") {
                    editor.togglePlayback()
                }
                .font(.title2)
                .frame(width: 28)
                Button("Next Edit", systemImage: "forward.end.fill") { editor.jump(forward: true) }
            }
            .buttonStyle(.plain)
            .labelStyle(.iconOnly)
            .disabled(editor.isOffline)

            Text("\(timecode(editor.plan.outputFrame(timelineFrame: editor.playhead))) / \(timecode(editor.plan.frameCount))")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .monospacedDigit()
        .padding(.horizontal, 16)
    }
}

private struct MissingFootageView: View {
    let root: FootageRoot
    let startOver: () -> Void
    @Environment(EditorModel.self) private var editor
    @State private var isChoosing = false

    var body: some View {
        ContentUnavailableView {
            Label("Connect “\(root.name)” to Continue", systemImage: "sdcard")
        } description: {
            Text("Your edits are safe. They need the original footage.")
        } actions: {
            HStack {
                Button("Locate…") { isChoosing = true }
                Button("Start Over", action: startOver)
            }
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder, .volume, .movie]) { result in
            guard let url = try? result.get() else { return }
            Task { await editor.reconnect(root, at: url) }
        }
    }
}
