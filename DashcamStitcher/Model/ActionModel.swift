import DashcamCore
import DashcamMedia
import Foundation

/// Looks through the footage in the background for rough driving and water. Each clip is only looked at once.
@Observable
final class ActionModel {
    enum Status: Equatable {
        case waiting
        /// Following the picture to see how the vehicle rocks.
        case measuring(done: Int, total: Int)
        /// Looking for water, which takes longer.
        case spotting(done: Int, total: Int)
        case finished(failed: Int)
    }

    /// Everything that should make looking start again when it changes.
    struct Job: Equatable {
        var isWanted: Bool
        var isOffline: Bool
        var moments: [Moment]
    }

    private struct Saved: Codable {
        var version: Int
        var clips: [ClipLocation: ClipAction]
    }

    private(set) var status = Status.waiting
    private(set) var found: [ClipLocation: ClipAction] = [:] { didSet { onFound?() } }
    @ObservationIgnored var onFound: (() -> Void)?

    private let store: ClipStore
    @ObservationIgnored private var hasLoaded = false
    @ObservationIgnored private var placed: (project: Project, found: [ClipLocation: ClipAction], track: ActionTrack)?
    private static let file = EditorModel.folder.appending(path: "Action.json")
    /// Raise this when scoring changes, so clips are looked at again.
    private static let version = 1

    init(store: ClipStore) {
        self.store = store
    }

    /// What was found, placed on the timeline. Kept until something changes, because it's needed on every scroll.
    func track(for project: Project) -> ActionTrack {
        if let placed, placed.project == project, placed.found == found { return placed.track }
        let track = project.action(from: found)
        placed = (project, found, track)
        return track
    }

    /// Goes through the clips that haven't been looked at yet. Cancelling keeps what's done.
    func look(_ job: Job) async {
        guard job.isWanted else { return }
        load()
        guard !job.isOffline else { status = .waiting; return }
        let clips = job.moments.compactMap(\.watchedClip?.location)
        var failed: Set<ClipLocation> = []

        for (index, location) in clips.enumerated() where found[location] == nil {
            status = .measuring(done: index, total: clips.count)
            let movement = try? await MotionMeter.movement(in: store.clip(at: location))
            if Task.isCancelled { return }
            if let movement {
                found[location] = ClipAction(movement: movement)
                save()
            } else {
                failed.insert(location)
            }
        }
        if #available(macOS 27, iOS 27, *), let spotter = WaterSpotter() {
            for (index, location) in clips.enumerated() where found[location] != nil && found[location]?.water == nil {
                status = .spotting(done: index, total: clips.count)
                let water = try? await spotter.water(in: store.clip(at: location))
                if Task.isCancelled { return }
                if let water {
                    found[location]?.water = water
                    save()
                } else {
                    failed.insert(location)
                }
            }
        }
        status = .finished(failed: failed.count)
    }

    func clear() {
        found = [:]
        placed = nil
        status = .waiting
        try? FileManager.default.removeItem(at: Self.file)
    }

    private func load() {
        guard !hasLoaded else { return }
        hasLoaded = true
        guard let data = try? Data(contentsOf: Self.file),
              let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.version == Self.version else { return }
        found.merge(saved.clips) { current, _ in current }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: EditorModel.folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(Saved(version: Self.version, clips: found)).write(to: Self.file, options: .atomic)
    }
}
