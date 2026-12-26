import DashcamCore
import DashcamMedia
import Foundation

/// Listens to the footage in the background and keeps what was said, so each clip is only heard once.
@Observable
final class TranscriptModel {
    enum Status: Equatable {
        case checking
        /// This device or language can't be transcribed.
        case unsupported
        /// The system's speech model has to be downloaded first, which the user decides.
        case needsDownload
        case downloading
        case downloadFailed
        case listening(done: Int, total: Int)
        case finished(failed: Int)
    }

    /// Everything that should make listening start again when it changes.
    struct Job: Equatable {
        var isWanted: Bool
        var isOffline: Bool
        var moments: [Moment]
        var attempt: Int
    }

    private(set) var status = Status.checking {
        didSet { if isSupported != (status != .unsupported) { isSupported.toggle() } }
    }
    /// Kept apart from `status`, which changes with every clip, so the menus only change when this does.
    private(set) var isSupported = true
    private(set) var spoken: [ClipLocation: [SpokenLine]] = [:]
    private(set) var attempt = 0
    /// Set to move the cursor to the search field.
    var wantsSearch = false

    private let store: ClipStore
    @ObservationIgnored private var mayDownload = false
    @ObservationIgnored private var hasLoaded = false
    private static let file = EditorModel.folder.appending(path: "Transcript.json")

    init(store: ClipStore) {
        self.store = store
    }

    /// Goes through the clips that haven't been heard yet. Cancelling keeps what's done.
    func listen(_ job: Job) async {
        guard job.isWanted else { return }
        load()
        guard let transcriber = await Transcriber() else { status = .unsupported; return }
        if !transcriber.isInstalled {
            guard mayDownload else { status = .needsDownload; return }
            status = .downloading
        }
        do {
            try await transcriber.prepare()
        } catch {
            if !Task.isCancelled { status = .downloadFailed }
            return
        }

        let clips = job.moments.compactMap(\.spokenClip?.location)
        let waiting = clips.filter { spoken[$0] == nil }
        guard !waiting.isEmpty, !job.isOffline else { status = .finished(failed: 0); return }
        defer { save() }
        var failed = 0
        for (index, location) in waiting.enumerated() {
            status = .listening(done: clips.count - waiting.count + index, total: clips.count)
            let lines = try? await transcriber.lines(in: store.clip(at: location))
            if Task.isCancelled { return }
            if let lines { spoken[location] = lines } else { failed += 1 }
        }
        status = .finished(failed: failed)
    }

    func download() {
        mayDownload = true
        attempt += 1
    }

    func tryAgain() { attempt += 1 }

    func clear() {
        spoken = [:]
        save()
    }

    private func load() {
        guard !hasLoaded else { return }
        hasLoaded = true
        guard let data = try? Data(contentsOf: Self.file),
              let saved = try? JSONDecoder().decode([ClipLocation: [SpokenLine]].self, from: data) else { return }
        spoken.merge(saved) { current, _ in current }
    }

    private func save() {
        if spoken.isEmpty {
            try? FileManager.default.removeItem(at: Self.file)
        } else {
            try? FileManager.default.createDirectory(at: EditorModel.folder, withIntermediateDirectories: true)
            try? JSONEncoder().encode(spoken).write(to: Self.file, options: .atomic)
        }
    }
}
