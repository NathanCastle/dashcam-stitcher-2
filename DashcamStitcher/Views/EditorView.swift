import DashcamCore
import SwiftUI
import UniformTypeIdentifiers

struct EditorView: View {
    @Environment(EditorModel.self) private var editor
    @State private var isAddingFootage = false
    @State private var isConfirmingStartOver = false
    @State private var zoom = 0.0
    @AppStorage("showsTranscript") private var showsTranscript = true
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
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
                }
                if hasTranscript, showsTranscript, sizeClass != .compact {
                    Divider()
                    TranscriptView()
                        .frame(width: 280)
                        .background(.background.secondary)
                }
            }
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
            #if os(macOS)
            ToolbarSpacer(.flexible)
            #endif
            ToolbarItem(placement: .primaryAction) { EnhanceControl() }
            ToolbarItem(placement: .primaryAction) {
                StampPicker()
            }
            ToolbarItem(placement: .primaryAction) { ExportButton() }
            if hasTranscript {
                ToolbarItem(placement: .primaryAction) {
                    Toggle("Transcript", systemImage: "text.bubble", isOn: $showsTranscript)
                        .help("Show what was said, and search it (⌘F)")
                }
            }
        }
        #if os(macOS)
        // Makes room for everything, including Export, in the smallest window.
        .toolbar(removing: .title)
        #endif
        .task(id: job) { await editor.transcript.listen(job) }
        .sheet(isPresented: Binding(
            get: { hasTranscript && showsTranscript && sizeClass == .compact }, set: { showsTranscript = $0 })
        ) {
            TranscriptView().presentationDetents([.medium, .large])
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

extension EditorView {
    private var hasTranscript: Bool { editor.transcript.status != .unsupported }

    private var job: TranscriptModel.Job {
        .init(
            isWanted: showsTranscript, isOffline: editor.isOffline, moments: editor.project.moments,
            attempt: editor.transcript.attempt)
    }
}

/// Two ways to get rid of what the dashcam prints on the picture, or neither.
private struct StampPicker: View {
    @Environment(EditorModel.self) private var editor

    var body: some View {
        HStack(spacing: 8) {
            Text("Logo and Time").foregroundStyle(.secondary)
            Picker("Logo and Time", selection: Binding(
                get: { editor.project.stampRemoval.method }, set: { editor.setStampRemoval($0) })
            ) {
                Text("Show").tag(StampRemoval.Method.off)
                Text("Blur").tag(StampRemoval.Method.blur)
                Text("Crop").tag(StampRemoval.Method.crop)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        .padding(.leading, 8)
        .help("Blur the dashcam’s logo, time and location, or crop them out of the picture, throughout the video")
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
