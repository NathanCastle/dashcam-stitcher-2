import DashcamCore
import SwiftUI

@main
struct DashcamStitcherApp: App {
    @State private var editor = EditorModel()
    @State private var browser = FootageBrowser()
    @State private var export = ExportModel()

    var body: some Scene {
        #if os(macOS)
        Window("Dashcam Stitcher", id: "main") { root }
            .defaultSize(width: 1200, height: 800)
            .commands { EditorCommands(editor: editor) }
        #else
        WindowGroup { root }
            .commands { EditorCommands(editor: editor) }
        #endif
    }

    private var root: some View {
        RootView()
            .environment(editor)
            .environment(browser)
            .environment(export)
    }
}

/// Shows the footage picker until there's something to edit, then the editor.
struct RootView: View {
    @Environment(EditorModel.self) private var editor
    @Environment(FootageBrowser.self) private var browser
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        Group {
            if editor.project.isEmpty {
                ImportView()
            } else {
                EditorView()
            }
        }
        #if os(macOS)
        .frame(minWidth: 910, minHeight: 560)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { HelpButton() }
        }
        #endif
        .task { await editor.restore() }
        .task { browser.watchForCards() }
        .onChange(of: browser.sources.map(\.url)) {
            Task { await editor.findMissingRoots() }
        }
        .onChange(of: undoManager, initial: true) { editor.undoManager = undoManager }
        #if DEBUG
        .task {
            // For quick checks: `-openFootage <folder>` skips the picker. Needs a build without the sandbox.
            if let path = UserDefaults.standard.string(forKey: "openFootage") {
                browser.open([URL(filePath: path)])
            }
        }
        #endif
    }
}

struct EditorCommands: Commands {
    let editor: EditorModel
    @AppStorage("showsTranscript") private var showsTranscript = true
    @AppStorage("showsAction") private var showsAction = true

    /// Menu shortcuts come before text fields, so ones without ⌘ are off while typing.
    private func plain(_ key: KeyEquivalent, modifiers: EventModifiers = []) -> KeyboardShortcut? {
        editor.editingTextID == nil && !editor.isSearching ? KeyboardShortcut(key, modifiers: modifiers) : nil
    }

    private func stampRemoval(_ method: StampRemoval.Method) -> Binding<Bool> {
        Binding(
            get: { editor.project.stampRemoval.method == method },
            set: { editor.setStampRemoval($0 ? method : .off) })
    }

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button("Find in Transcript") {
                showsTranscript = true
                editor.transcript.wantsSearch = true
            }
            .keyboardShortcut("f")
            .disabled(editor.project.isEmpty || editor.transcript.status == .unsupported)
        }
        CommandGroup(before: .toolbar) {
            Toggle("Show Transcript", isOn: $showsTranscript)
                .keyboardShortcut("t", modifiers: [.command, .option])
                .disabled(editor.project.isEmpty || editor.transcript.status == .unsupported)
        }
        CommandGroup(before: .toolbar) {
            Toggle("Show Action", isOn: $showsAction)
                .keyboardShortcut("a", modifiers: [.command, .option])
                .disabled(editor.project.isEmpty)
        }
        CommandMenu("Segment") {
            Button("Split at Playhead") { editor.split() }
                .keyboardShortcut("b")
                .disabled(!editor.canSplit)
            Button("Merge at Nearest Split") { editor.merge() }
                .keyboardShortcut("j")
                .disabled(!editor.canMerge)
            Button("Duplicate") { editor.duplicate() }
                .keyboardShortcut("d")
                .disabled(editor.currentSegment == nil)
            Button(editor.currentSegment?.settings.isHidden == true ? "Show in Video" : "Hide from Video") {
                editor.updateSettings("Hide") { $0.isHidden.toggle() }
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])
            .disabled(editor.currentSegment == nil)
            Button("Apply Cameras and Sound to Later Segments") { editor.applySettingsToLater() }
                .disabled(!editor.canApplySettingsToLater)
            Button("Delete") { editor.deleteSegment() }
                .keyboardShortcut(plain(.delete))
                .disabled(editor.project.segments.count < 2)
        }
        CommandMenu("Annotate") {
            Toggle("Enhance Colors", isOn: Binding(
                get: { editor.project.enhancement.isOn }, set: { _ in editor.toggleEnhancement() }))
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(editor.project.isEmpty)
            Toggle("Straighten Lines", isOn: Binding(
                get: { editor.project.straightening.isOn }, set: { _ in editor.toggleStraightening() }))
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(!editor.project.canStraighten)
            Divider()
            Group {
                Toggle("Blur Time, Location and Logo", isOn: stampRemoval(.blur))
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                Toggle("Crop Out Time, Location and Logo", isOn: stampRemoval(.crop))
                    .keyboardShortcut("k", modifiers: [.command, .shift])
            }
            .disabled(editor.project.isEmpty)
            Button("Reset Blur Position") { editor.resetStampBlur() }
                .disabled(editor.project.stampRemoval.method != .blur || editor.project.stampRemoval.adjusted.isEmpty)
            Divider()
            Group {
                Button("Add Text") { editor.addAnnotation(.text("Text")) }
                Button("Add Blur") { editor.addAnnotation(.blur) }
                Button("Add Block") { editor.addAnnotation(.block) }
            }
            .disabled(editor.currentSegment?.settings.isHidden != false)
        }
        CommandMenu("Playback") {
            Button(editor.isPlaying ? "Pause" : "Play") { editor.togglePlayback() }
                .keyboardShortcut(plain(.space))
            Divider()
            Button("Forward One Frame") { editor.step(by: 1) }
                .keyboardShortcut(plain(.rightArrow))
            Button("Back One Frame") { editor.step(by: -1) }
                .keyboardShortcut(plain(.leftArrow))
            Button("Forward One Second") { editor.step(by: 30) }
                .keyboardShortcut(plain(.rightArrow, modifiers: .shift))
            Button("Back One Second") { editor.step(by: -30) }
                .keyboardShortcut(plain(.leftArrow, modifiers: .shift))
            Button("Next Edit") { editor.jump(forward: true) }
                .keyboardShortcut(plain(.downArrow))
            Button("Previous Edit") { editor.jump(forward: false) }
                .keyboardShortcut(plain(.upArrow))
            Divider()
            Group {
                Button("Next Action") { editor.jumpToAction(forward: true) }
                    .keyboardShortcut(plain(.rightArrow, modifiers: .option))
                Button("Previous Action") { editor.jumpToAction(forward: false) }
                    .keyboardShortcut(plain(.leftArrow, modifiers: .option))
            }
            .disabled(!showsAction || editor.actionTrack.moments.isEmpty)
        }
    }
}
