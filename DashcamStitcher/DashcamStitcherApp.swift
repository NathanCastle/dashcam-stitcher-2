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
        .frame(minWidth: 860, minHeight: 560)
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

    var body: some Commands {
        CommandMenu("Segment") {
            Button("Split at Playhead") { editor.split() }
                .keyboardShortcut("b")
                .disabled(!editor.canSplit)
            Button("Duplicate") { editor.duplicate() }
                .keyboardShortcut("d")
                .disabled(editor.currentSegment == nil)
            Button(editor.currentSegment?.settings.isHidden == true ? "Show in Video" : "Hide from Video") {
                editor.updateSettings("Hide") { $0.isHidden.toggle() }
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])
            .disabled(editor.currentSegment == nil)
            Button("Delete") { editor.deleteSegment() }
                .keyboardShortcut(.delete, modifiers: [])
                .disabled(editor.project.segments.count < 2)
        }
        CommandMenu("Playback") {
            Button(editor.isPlaying ? "Pause" : "Play") { editor.togglePlayback() }
                .keyboardShortcut(.space, modifiers: [])
            Divider()
            Button("Forward One Frame") { editor.step(by: 1) }
                .keyboardShortcut(.rightArrow, modifiers: [])
            Button("Back One Frame") { editor.step(by: -1) }
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button("Forward One Second") { editor.step(by: 30) }
                .keyboardShortcut(.rightArrow, modifiers: .shift)
            Button("Back One Second") { editor.step(by: -30) }
                .keyboardShortcut(.leftArrow, modifiers: .shift)
            Button("Next Edit") { editor.jump(forward: true) }
                .keyboardShortcut(.downArrow, modifiers: [])
            Button("Previous Edit") { editor.jump(forward: false) }
                .keyboardShortcut(.upArrow, modifiers: [])
        }
    }
}
