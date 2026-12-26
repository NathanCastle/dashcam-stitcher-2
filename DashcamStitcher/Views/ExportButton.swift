import DashcamCore
import DashcamMedia
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Starts an export, then shows its progress in the same place.
struct ExportButton: View {
    @Environment(EditorModel.self) private var editor
    @Environment(ExportModel.self) private var export
    @State private var isShowingStatus = false

    var body: some View {
        Group {
            if case .running(let progress, _) = export.state {
                Button { isShowingStatus.toggle() } label: {
                    HStack(spacing: 8) {
                        ProgressView(value: progress).progressViewStyle(.linear).frame(width: 80)
                        Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                    }
                }
            } else {
                Button("Export", systemImage: "square.and.arrow.up", action: { export.start(from: editor) })
                    .labelStyle(.titleAndIcon)
                    .buttonStyle(.borderedProminent)
                    .help("Save the finished video (\(Shortcut.export.symbols))")
                    .disabled(!editor.canExport)
            }
        }
        .popover(isPresented: $isShowingStatus, arrowEdge: .bottom) { ExportStatus().padding(16).frame(width: 300) }
        .onChange(of: isFinished) { if isFinished { isShowingStatus = true } }
        .onChange(of: isShowingStatus) { if !isShowingStatus { export.dismiss() } }
    }

    private var isFinished: Bool {
        switch export.state {
        case .finished, .failed: true
        case .idle, .running: false
        }
    }
}

extension ExportModel {
    /// Asks where to save, then starts.
    func start(from editor: EditorModel) {
        guard let rendering = editor.rendering, !isRunning else { return }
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

private struct ExportStatus: View {
    @Environment(ExportModel.self) private var export

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch export.state {
            case .running(let progress, let started):
                Text("Exporting").font(.headline)
                Text(remaining(progress, since: started)).foregroundStyle(.secondary)
                Button("Cancel Export", role: .cancel) { export.cancel() }
            case .finished(let url):
                Label("Your video is ready", systemImage: "checkmark.circle.fill").font(.headline)
                HStack {
                    #if os(macOS)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    #endif
                    ShareLink(item: url)
                }
            case .failed(let message):
                Text("Export Didn’t Finish").font(.headline)
                Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            case .idle:
                Text("Export cancelled").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func remaining(_ progress: Double, since started: Date) -> String {
        let elapsed = Date.now.timeIntervalSince(started)
        guard progress > 0.02, elapsed > 3 else { return "Estimating time…" }
        let left = elapsed / progress * (1 - progress)
        return left < 60 ? "Less than a minute left" : "About \(roughLength(left)) left"
    }
}
