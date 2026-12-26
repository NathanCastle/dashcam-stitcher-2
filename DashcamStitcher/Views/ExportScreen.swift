import SwiftUI
#if os(macOS)
import AppKit
#endif

extension View {
    /// Covers everything with the export's progress, then its result. Nothing underneath can be used until it's closed.
    func locksWhileExporting() -> some View { modifier(ExportLock()) }
}

private struct ExportLock: ViewModifier {
    @Environment(ExportModel.self) private var export

    func body(content: Content) -> some View {
        #if os(macOS)
        // The editor stays underneath, so it's exactly as it was afterwards.
        content
            .disabled(export.isActive)
            .accessibilityHidden(export.isActive)
            .overlay { if export.isActive { ExportScreen().transition(.opacity) } }
            .animation(.easeOut(duration: 0.2), value: export.isActive)
            .toolbarVisibility(export.isActive ? .hidden : .automatic, for: .windowToolbar)
            .windowDismissBehavior(export.isRunning ? .disabled : .automatic)
        #else
        content.fullScreenCover(isPresented: .constant(export.isActive)) { ExportScreen() }
        #endif
    }
}

private struct ExportScreen: View {
    @Environment(ExportModel.self) private var export

    var body: some View {
        VStack(spacing: 20) {
            switch export.state {
            case .running(let progress, let started): running(progress, since: started)
            case .finished(let url): finished(url)
            case .failed(let message): failed(message)
            case .idle: EmptyView()
            }
        }
        .multilineTextAlignment(.center)
        .controlSize(.large)
        .frame(maxWidth: 420)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Rectangle().fill(.background).ignoresSafeArea() }
        .contentShape(.rect)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    @ViewBuilder
    private func running(_ progress: Double, since started: Date) -> some View {
        icon("film.stack", .tint)
        Text("Exporting Your Video").font(.largeTitle.bold())
        VStack(spacing: 8) {
            ProgressView(value: progress).accessibilityLabel("Export progress")
            HStack {
                Text(progress, format: .percent.precision(.fractionLength(0)))
                Spacer()
                Text(remaining(progress, since: started))
            }
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
        Text("Keep your card or drive connected until this finishes.").foregroundStyle(.secondary)
        // No Escape key, because one stray press could throw away a long export.
        Button(export.isCancelling ? "Canceling…" : "Cancel Export") { export.cancel() }
            .disabled(export.isCancelling)
            .padding(.top, 8)
    }

    @ViewBuilder
    private func finished(_ url: URL) -> some View {
        icon("checkmark.circle.fill", .green)
        Text("Your Video Is Ready").font(.largeTitle.bold())
        Text(url.lastPathComponent).foregroundStyle(.secondary)
        HStack(spacing: 12) {
            #if os(macOS)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            #endif
            ShareLink(item: url)
            doneButton
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private func failed(_ message: String) -> some View {
        icon("exclamationmark.triangle.fill", .orange)
        Text("Export Didn’t Finish").font(.largeTitle.bold())
        Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        doneButton.padding(.top, 8)
    }

    private var doneButton: some View {
        Button("Done") { export.dismiss() }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
    }

    private func icon(_ name: String, _ style: some ShapeStyle) -> some View {
        Image(systemName: name).font(.system(size: 56)).foregroundStyle(style).accessibilityHidden(true)
    }

    private func remaining(_ progress: Double, since started: Date) -> String {
        let elapsed = Date.now.timeIntervalSince(started)
        guard progress > 0.02, elapsed > 3 else { return "Estimating time…" }
        let left = elapsed / progress * (1 - progress)
        return left < 60 ? "Less than a minute left" : "About \(roughLength(left)) left"
    }
}

#if os(macOS)
/// Asks before quitting in the middle of an export, which would lose it.
final class AppDelegate: NSObject, NSApplicationDelegate {
    var export: ExportModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let export, export.isRunning else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit and stop exporting?"
        alert.informativeText = "The video isn’t finished, so it won’t be saved. Your edit is safe."
        alert.addButton(withTitle: "Keep Exporting")
        alert.addButton(withTitle: "Quit")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        export.cancel()
        Task {
            // Lets the exporter remove its unfinished file.
            await export.ended()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
#endif
