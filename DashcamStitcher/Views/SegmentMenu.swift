import DashcamCore
import SwiftUI

/// Everything that can be done to the segment under the playhead. The menu bar and the timeline's right-click menu
/// both use it, so they always offer the same things.
struct SegmentMenuItems: View {
    /// Right-click menus are shorter, and leave out shortcuts as macOS does.
    let isContextual: Bool
    @Environment(EditorModel.self) private var editor

    var body: some View {
        let settings = editor.currentSegment?.settings
        let isHidden = settings?.isHidden == true
        Button(isContextual ? "Split" : "Split at Playhead", systemImage: "scissors") { editor.split() }
            .keyboardShortcut(shortcut(.split))
            .disabled(!editor.canSplit)
        Button(isContextual ? "Merge" : "Merge at Nearest Split", systemImage: "arrow.right.and.line.vertical.and.arrow.left") {
            editor.merge()
        }
        .keyboardShortcut(shortcut(.merge))
        .disabled(!editor.canMerge)
        Button("Duplicate", systemImage: "plus.square.on.square") { editor.duplicate() }
            .keyboardShortcut(shortcut(.duplicate))
            .disabled(settings == nil)
        Button(isHidden ? "Show in Video" : "Hide from Video", systemImage: isHidden ? "eye" : "eye.slash") { editor.toggleHidden() }
            .keyboardShortcut(shortcut(.hide))
            .disabled(settings == nil)
        Divider()
        Group {
            if let settings, editor.plan.cameras.count > 1 {
                Menu("Cameras", systemImage: "rectangle.inset.bottomright.filled") { cameraItems(settings) }
            }
            Menu("Sound", systemImage: "speaker.wave.2") { soundItems(settings) }
            if isContextual { Menu("Add", systemImage: "plus.viewfinder") { AnnotationButtons() } }
        }
        .disabled(settings == nil || isHidden)
        Button("Apply Cameras and Sound to Later Segments", systemImage: "arrow.right.to.line") { editor.applySettingsToLater() }
            .keyboardShortcut(shortcut(.applyToRest))
            .disabled(!editor.canApplySettingsToLater)
        Divider()
        Button("Delete", systemImage: "trash") { editor.deleteSegment() }
            // Menu shortcuts come before text fields, so ones without ⌘ are off while typing.
            .keyboardShortcut(editor.isTyping ? nil : shortcut(.delete))
            .disabled(editor.project.segments.count < 2)
    }

    private func shortcut(_ shortcut: Shortcut?) -> Shortcut? { isContextual ? nil : shortcut }

    @ViewBuilder
    private func cameraItems(_ settings: SegmentSettings) -> some View {
        let cameras = editor.plan.cameras
        let current = LayoutChoice(settings, cameras: cameras)
        if cameras.count == 2 {
            ForEach(Array(LayoutChoice.all(for: cameras).enumerated()), id: \.element) { index, choice in
                item(choice.name, isOn: choice == current, .layout(index)) { editor.setLayout(choice) }
            }
        } else {
            Section("Main Picture") {
                ForEach(Array(cameras.enumerated()), id: \.element) { index, camera in
                    item(camera.name, isOn: camera == current.fullscreen, .layout(index)) {
                        editor.setLayout(.init(fullscreen: camera, mini: current.mini == camera ? current.fullscreen : current.mini))
                    }
                }
            }
            Section("Mini View") {
                item("None", isOn: current.mini == nil, .mini(0)) {
                    editor.setLayout(.init(fullscreen: current.fullscreen, mini: nil))
                }
                ForEach(Array(cameras.enumerated()), id: \.element) { index, camera in
                    item(camera.name, isOn: camera == current.mini, .mini(index + 1)) {
                        editor.setLayout(.init(fullscreen: current.fullscreen, mini: camera))
                    }
                    .disabled(camera == current.fullscreen)
                }
            }
        }
    }

    @ViewBuilder
    private func soundItems(_ settings: SegmentSettings?) -> some View {
        let cameras = editor.plan.cameras
        ForEach(Array(cameras.enumerated()), id: \.element) { index, camera in
            item(
                cameras.count == 1 ? "Sound On" : "Sound from \(camera.name)", isOn: settings?.audio == .camera(camera), .sound(index)
            ) { editor.setSound(.camera(camera)) }
        }
        Divider()
        item("Muted", isOn: settings?.audio == .muted, .mute) { editor.toggleSound() }
    }

    /// A choice with a check mark.
    private func item(_ name: String, isOn: Bool, _ keys: Shortcut?, action: @escaping () -> Void) -> some View {
        Toggle(name, isOn: Binding(get: { isOn }, set: { _ in action() })).keyboardShortcut(shortcut(keys))
    }
}

/// Which cameras are in the picture.
struct LayoutChoice: Hashable {
    let fullscreen: Camera
    let mini: Camera?

    init(fullscreen: Camera, mini: Camera?) {
        self.fullscreen = fullscreen
        self.mini = mini
    }

    init(_ settings: SegmentSettings, cameras: [Camera]) {
        self.init(fullscreen: settings.fullscreen, mini: settings.showsMini ? settings.miniCamera(from: cameras) : nil)
    }

    /// Each camera alone, then each with the other as the mini view.
    static func all(for cameras: [Camera]) -> [Self] {
        cameras.map { Self(fullscreen: $0, mini: nil) }
            + cameras.flatMap { main in cameras.filter { $0 != main }.map { Self(fullscreen: main, mini: $0) } }
    }

    var name: String {
        mini.map { "\(fullscreen.name) with mini \($0.rawValue)" } ?? fullscreen.name
    }
}

#if os(macOS)
/// Opens a menu where the user right-clicks, after saying where that was. SwiftUI's own menus don't say.
struct RightClickMenu<Items: View>: NSViewRepresentable {
    @ViewBuilder let items: () -> Items
    /// Runs before the menu opens, so the menu can depend on it.
    let onOpen: (CGPoint) -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }

    func updateNSView(_ view: Catcher, context: Context) {
        view.makeMenu = { point in
            onOpen(point)
            return NSHostingMenu(rootView: items())
        }
    }

    /// Only there for right-clicks. Everything else goes to the views behind it.
    final class Catcher: NSView {
        var makeMenu: ((CGPoint) -> NSMenu)?

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            let isRightClick = event.type == .rightMouseDown
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            return isRightClick ? super.hitTest(point) : nil
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            makeMenu?(convert(event.locationInWindow, from: nil))
        }
    }
}
#endif
