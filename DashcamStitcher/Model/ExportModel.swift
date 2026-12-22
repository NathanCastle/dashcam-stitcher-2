import DashcamCore
import DashcamMedia
import Foundation

@Observable
final class ExportModel {
    enum State {
        case idle
        case running(progress: Double, started: Date)
        case finished(URL)
        case failed(String)
    }

    private(set) var state = State.idle
    @ObservationIgnored private var task: Task<Void, Never>?

    var isRunning: Bool {
        if case .running = state { true } else { false }
    }

    func start(_ rendering: Rendering, plan: RenderPlan, to url: URL) {
        guard !isRunning else { return }
        let started = Date.now
        state = .running(progress: 0, started: started)
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Exporting video")
        task = Task {
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                try await VideoExporter.export(rendering, plan: plan, to: url) { progress in
                    Task { @MainActor in
                        guard case .running(let shown, let current) = self.state, current == started,
                              progress - shown >= 0.002 else { return }
                        self.state = .running(progress: progress, started: started)
                    }
                }
                state = .finished(url)
            } catch VideoExporter.Failure.notEnoughSpace(let needed) {
                let size = needed.formatted(.byteCount(style: .file))
                state = .failed("There isn’t enough free space. This video needs about \(size).")
            } catch {
                state = Task.isCancelled
                    ? .idle : .failed("The export stopped. Check that the footage is still connected, then try again.")
            }
        }
    }

    func cancel() { task?.cancel() }

    func dismiss() {
        if !isRunning { state = .idle }
    }
}
