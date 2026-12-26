import DashcamCore
import DashcamMedia
import SwiftUI
#if os(macOS)
import AppKit
#endif

struct ExportButton: View {
    @Environment(EditorModel.self) private var editor
    @Environment(ExportModel.self) private var export

    var body: some View {
        Button("Export", systemImage: "square.and.arrow.up") { export.start(from: editor) }
            .labelStyle(.titleAndIcon)
            .buttonStyle(.borderedProminent)
            .help("Save the finished video (\(Shortcut.export.symbols))")
            .disabled(!editor.canExport)
    }
}

extension ExportModel {
    /// Asks where to save, then starts.
    func start(from editor: EditorModel) {
        guard let rendering = editor.rendering, !isActive else { return }
        editor.pause()
        let plan = editor.plan
        let name = Self.suggestedName(for: editor.project)
        #if os(macOS)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = name
        let size = VideoExporter.estimatedBytes(frameCount: plan.frameCount, size: rendering.fullSize)
        panel.message = "\(timecode(plan.frameCount)) video, about \(size.formatted(.byteCount(style: .file)))"
        panel.directoryURL = .moviesDirectory
        guard let window = NSApp.keyWindow else { return }
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url { self.start(rendering, plan: plan, to: url) }
        }
        #else
        start(rendering, plan: plan, to: .temporaryDirectory.appending(path: name))
        #endif
    }

    private static func suggestedName(for project: Project) -> String {
        guard let clock = project.cameraClock(at: 0) else { return "Dashcam.mp4" }
        var style = Date.ISO8601FormatStyle().year().month().day()
        style.timeZone = .gmt
        return "Dashcam \(clock.formatted(style)).mp4"
    }
}
