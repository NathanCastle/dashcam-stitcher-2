import DashcamCore
import SwiftUI
import UniformTypeIdentifiers

struct EditorView: View {
    @Environment(EditorModel.self) private var editor
    @State private var width = CGFloat.infinity
    @AppStorage("showsTranscript") private var showsTranscript = true
    @AppStorage("showsAction") private var showsAction = true
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        @Bindable var editor = editor
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    Group {
                        if let root = editor.missingRoots.first {
                            MissingFootageView(root: root, startOver: { editor.isConfirmingStartOver = true })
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
            // In front, so its shortcut hints can cover what's above.
            SegmentBar(zoom: $editor.zoom).zIndex(1)
            TimelineView(zoom: $editor.zoom)
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button("Add Footage", systemImage: "plus") { editor.isAddingFootage = true }
                    .help("Add more footage (\(Shortcut.addFootage.symbols))")
                Button("Start Over", systemImage: "trash") { editor.isConfirmingStartOver = true }
                    .help("Clear the timeline and choose new footage (\(Shortcut.startOver.symbols))")
            }
            ToolbarItemGroup(placement: .navigation) { UndoButtons() }
            #if os(macOS)
            ToolbarSpacer(.flexible)
            #endif
            ToolbarItem(placement: .primaryAction) { EnhanceControl(isCompact: isNarrow) }
            if editor.canSuperEnhance {
                ToolbarItem(placement: .primaryAction) { SuperEnhanceControl(isCompact: isNarrow) }
            }
            if editor.project.canStraighten {
                ToolbarItem(placement: .primaryAction) { StraightenControl(isCompact: isNarrow) }
            }
            // Separate items, because the toolbar doesn't measure one again when its content changes size.
            if isNarrow {
                ToolbarItem(placement: .primaryAction) { StampPicker(isCompact: true) }
            } else {
                ToolbarItem(placement: .primaryAction) { StampPicker(isCompact: false) }
            }
            ToolbarItem(placement: .primaryAction) { ExportButton() }
            ToolbarItem(placement: .primaryAction) {
                Toggle("Action", systemImage: "bolt", isOn: $showsAction)
                    .help("Show where the action is: rough driving and water")
            }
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
        .task(id: actionJob) { await editor.action.look(actionJob) }
        .sheet(isPresented: Binding(
            get: { hasTranscript && showsTranscript && sizeClass == .compact }, set: { showsTranscript = $0 })
        ) {
            TranscriptView().presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $editor.isAddingFootage) {
            ImportView(onDone: { editor.isAddingFootage = false })
                #if os(macOS)
                .frame(width: 680, height: 520)
                #endif
        }
        .confirmationDialog("Start over with new footage?", isPresented: $editor.isConfirmingStartOver) {
            Button("Start Over", role: .destructive) { editor.startOver() }
        } message: {
            Text("This clears your edits. Your original footage isn’t changed.")
        }
    }
}

extension EditorView {
    private var hasTranscript: Bool { editor.transcript.isSupported }

    /// Whether the toolbar has to be tighter for Export to fit. Enhance and Straighten each add a slider once they're on.
    private var isNarrow: Bool {
        let sliders = [editor.project.enhancement.isOn, editor.project.straightening.isOn].count { $0 }
        return width < (editor.canSuperEnhance ? 1120 : 1000) + 90 * CGFloat(sliders)
    }

    private var job: TranscriptModel.Job {
        .init(
            isWanted: showsTranscript, isOffline: editor.isOffline, moments: editor.project.moments,
            attempt: editor.transcript.attempt)
    }

    private var actionJob: ActionModel.Job {
        .init(isWanted: showsAction, isOffline: editor.isOffline, moments: editor.project.moments)
    }
}

/// Undo and redo, which say what they'll change.
private struct UndoButtons: View {
    @Environment(EditorModel.self) private var editor

    var body: some View {
        Button("Undo", systemImage: "arrow.uturn.backward") { editor.undo() }
            .disabled(editor.undoTitle == nil)
            .help("\(editor.undoTitle ?? "Undo") (⌘Z)")
        Button("Redo", systemImage: "arrow.uturn.forward") { editor.redo() }
            .disabled(editor.redoTitle == nil)
            .help("\(editor.redoTitle ?? "Redo") (⇧⌘Z)")
    }
}

/// Two ways to get rid of what the dashcam prints on the picture, or neither.
private struct StampPicker: View {
    let isCompact: Bool
    @Environment(EditorModel.self) private var editor

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if isCompact { Image(systemName: "clock") } else { Text("Logo and Time") }
            }
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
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
    @AppStorage("showsAction") private var showsAction = true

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
                if showsAction { actionButton(forward: false) }
                Button("Previous Edit", systemImage: "backward.end.fill") { editor.jump(forward: false) }
                Button(editor.isPlaying ? "Pause" : "Play", systemImage: editor.isPlaying ? "pause.fill" : "play.fill") {
                    editor.togglePlayback()
                }
                .font(.title2)
                .frame(width: 28)
                Button("Next Edit", systemImage: "forward.end.fill") { editor.jump(forward: true) }
                if showsAction { actionButton(forward: true) }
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

    private func actionButton(forward: Bool) -> some View {
        let track = editor.actionTrack
        let target = forward ? track.moment(after: editor.playhead) : track.moment(before: editor.playhead)
        let name = forward ? "Next Action" : "Previous Action"
        return Button { editor.jumpToAction(forward: forward) } label: {
            HStack(spacing: 1) {
                if !forward { Image(systemName: "chevron.left") }
                Image(systemName: "bolt.fill")
                if forward { Image(systemName: "chevron.right") }
            }
            .contentShape(.rect)
        }
        .disabled(target == nil)
        .help("\(name) (\(forward ? "⌥→" : "⌥←"))")
        .accessibilityLabel(name)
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
                #if os(macOS)
                HelpLink { AppHelp.open(.card) }
                #endif
            }
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder, .volume, .movie]) { result in
            guard let url = try? result.get() else { return }
            Task { await editor.reconnect(root, at: url) }
        }
    }
}
