import DashcamCore
import SwiftUI

@main
struct DashcamStitcherApp: App {
    @State private var editor = EditorModel()
    @State private var browser = FootageBrowser()
    @State private var export = ExportModel()
    #if os(macOS)
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    #endif
    #if SPARKLE
    @State private var updater = Updater()
    #endif

    var body: some Scene {
        #if os(macOS)
        Window("Dashcam Stitcher", id: "main") { root }
            .defaultSize(width: 1200, height: 800)
            .commands {
                EditorCommands(editor: editor, export: export)
                #if SPARKLE
                UpdateCommands(updater: updater, export: export)
                #endif
            }
        #else
        WindowGroup { root }
            .commands { EditorCommands(editor: editor, export: export) }
        #endif
    }

    private var root: some View {
        RootView()
            .locksWhileExporting()
            #if os(macOS)
            .task {
                delegate.export = export
                WindowsUndoKeys.start { !export.isActive }
                #if SPARKLE
                updater.start { export.isActive }
                #endif
            }
            #endif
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
