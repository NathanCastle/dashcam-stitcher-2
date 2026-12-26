import DashcamCore
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The menu bar.
///
/// Don't read `editor.playhead` here, even indirectly. The menus would be built again on every frame, and flicker.
struct EditorCommands: Commands {
    let editor: EditorModel
    let export: ExportModel
    @AppStorage("showsTranscript") private var showsTranscript = true
    @AppStorage("showsAction") private var showsAction = true

    /// Menu shortcuts come before text fields, so ones without ⌘ are off while typing.
    private func plain(_ key: KeyEquivalent, modifiers: EventModifiers = []) -> KeyboardShortcut? {
        editor.isTyping ? nil : KeyboardShortcut(key, modifiers: modifiers)
    }

    private func stampRemoval(_ method: StampRemoval.Method) -> Binding<Bool> {
        Binding(
            get: { editor.project.stampRemoval.method == method },
            set: { editor.setStampRemoval($0 ? method : .off) })
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Footage…", systemImage: "plus") {
                if editor.project.isEmpty { editor.wantsFilePicker = true } else { editor.isAddingFootage = true }
            }
            .keyboardShortcut(.addFootage)
            Button("Export…", systemImage: "square.and.arrow.up") { export.start(from: editor) }
                .keyboardShortcut(.export)
                .disabled(!editor.canExport || export.isRunning)
            Divider()
            Button("Start Over…", systemImage: "trash") { editor.isConfirmingStartOver = true }
                .keyboardShortcut(.startOver)
                .disabled(editor.project.isEmpty)
        }
        CommandGroup(after: .textEditing) {
            Button("Find in Transcript") {
                showsTranscript = true
                editor.transcript.wantsSearch = true
            }
            .keyboardShortcut("f")
            .disabled(editor.project.isEmpty || !editor.transcript.isSupported)
        }
        CommandGroup(before: .toolbar) {
            Toggle("Show Transcript", isOn: $showsTranscript)
                .keyboardShortcut("t", modifiers: [.command, .option])
                .disabled(editor.project.isEmpty || !editor.transcript.isSupported)
            Toggle("Show Action", isOn: $showsAction)
                .keyboardShortcut("a", modifiers: [.command, .option])
                .disabled(editor.project.isEmpty)
            Divider()
            Group {
                Button("Zoom In") { editor.zoom(by: 0.1) }.keyboardShortcut(.zoomIn)
                Button("Zoom Out") { editor.zoom(by: -0.1) }.keyboardShortcut(.zoomOut)
                Button("Zoom to Fit") { editor.zoom = 0 }.keyboardShortcut(.zoomToFit)
            }
            .disabled(editor.project.isEmpty)
            Divider()
        }
        CommandMenu("Segment") {
            SegmentMenuItems(isContextual: false).environment(editor)
            Divider()
            Button("Mute or Unmute Spoken Line", systemImage: "text.bubble") { editor.toggleSoundOfCurrentLine() }
                .keyboardShortcut(.muteLine)
                .disabled(editor.project.isEmpty || !editor.transcript.isSupported)
        }
        CommandMenu("Annotate") {
            Toggle("Enhance Colors", isOn: Binding(
                get: { editor.project.enhancement.isOn }, set: { _ in editor.toggleEnhancement() }))
                .keyboardShortcut(.enhance)
                .disabled(editor.project.isEmpty)
            if editor.canSuperEnhance {
                Toggle("Super Enhance", isOn: Binding(
                    get: { editor.project.noiseReduction.isOn }, set: { _ in editor.toggleSuperEnhance() }))
                    .keyboardShortcut(.superEnhance)
                    .disabled(editor.project.isEmpty)
            }
            Toggle("Straighten Lines", isOn: Binding(
                get: { editor.project.straightening.isOn }, set: { _ in editor.toggleStraightening() }))
                .keyboardShortcut(.straighten)
                .disabled(!editor.project.canStraighten)
            Divider()
            Group {
                Toggle("Blur Time, Location and Logo", isOn: stampRemoval(.blur)).keyboardShortcut(.blurStamp)
                Toggle("Crop Out Time, Location and Logo", isOn: stampRemoval(.crop)).keyboardShortcut(.cropStamp)
            }
            .disabled(editor.project.isEmpty)
            Button("Reset Blur Position") { editor.resetStampBlur() }
                .disabled(editor.project.stampRemoval.method != .blur || editor.project.stampRemoval.adjusted.isEmpty)
            Divider()
            Group {
                Button("Add Text") { editor.addAnnotation(.text("Text")) }.keyboardShortcut(.addText)
                Button("Add Blur") { editor.addAnnotation(.blur) }.keyboardShortcut(.addBlur)
                Button("Add Block") { editor.addAnnotation(.block) }.keyboardShortcut(.addBlock)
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
            .disabled(!showsAction || !editor.hasAction)
        }
    }
}

#if os(macOS)
/// Lets Ctrl+Z, Ctrl+Y and Ctrl+Shift+Z undo and redo, for people used to Windows. The menus don't mention it.
enum WindowsUndoKeys {
    private static var monitor: Any?

    static func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let action = action(for: event) else { return event }
            // The same as choosing it in the Edit menu, so it also undoes typing in a text field.
            NSApp.sendAction(action, to: nil, from: nil)
            return nil
        }
    }

    /// What a Windows shortcut for undo or redo should do. Nil for any other key.
    private static func action(for event: NSEvent) -> Selector? {
        switch (event.charactersIgnoringModifiers?.lowercased(), event.modifierFlags.intersection([.command, .control, .option, .shift])) {
        case ("z", .control): Selector(("undo:"))
        case ("z", [.control, .shift]), ("y", .control): Selector(("redo:"))
        default: nil
        }
    }
}
#endif
