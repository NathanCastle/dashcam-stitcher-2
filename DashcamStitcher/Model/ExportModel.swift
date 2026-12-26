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

    private(set) var state = State.idle {
        didSet { refresh() }
    }
    /// Whether an export or its result is on screen. Stored, along with `isRunning`, because `state` changes with every bit
    /// of progress and the menus would be rebuilt each time.
    private(set) var isActive = false
    private(set) var isRunning = false
    private(set) var isCancelling = false
    @ObservationIgnored private var task: Task<Void, Never>?

    func start(_ rendering: Rendering, plan: RenderPlan, to url: URL) {
        guard !isRunning else { return }
        let started = Date.now
        isCancelling = false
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

    func cancel() {
        isCancelling = true
        task?.cancel()
    }

    /// Waits until there's no export running.
    func ended() async { await task?.value }

    func dismiss() {
        if !isRunning { state = .idle }
    }

    private func refresh() {
        let (active, running) = switch state {
        case .idle: (false, false)
        case .running: (true, true)
        case .finished, .failed: (true, false)
        }
        if active != isActive { isActive = active }
        if running != isRunning { isRunning = running }
    }
}
