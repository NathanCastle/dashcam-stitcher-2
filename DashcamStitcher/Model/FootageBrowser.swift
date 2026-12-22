import CoreGraphics
import DashcamCore
import DashcamMedia
import Foundation
#if os(macOS)
import AppKit
#endif

/// Finds memory cards and lists the footage on them.
@Observable
final class FootageBrowser {
    struct Source: Identifiable {
        enum State {
            /// macOS needs the user to allow access to a card once.
            case needsAccess
            case scanning
            case ready([FoundDay])
            case failed
        }

        let id: UUID
        let name: String
        let url: URL
        let isCard: Bool
        var root: FootageRoot?
        var state: State
        var selected: Set<FoundMoment.ID> = []

        var days: [FoundDay] {
            if case .ready(let days) = state { days } else { [] }
        }
        /// Every camera with footage here, in display order.
        var cameras: [Camera] { Set(days.flatMap(\.moments).flatMap(\.clips.keys)).sorted() }
        var selectedMoments: [FoundMoment] {
            days.flatMap(\.moments).filter { selected.contains($0.id) }
        }
    }

    private(set) var sources: [Source] = []
    var currentID: Source.ID?
    /// The last moment clicked, where a Shift-click range starts.
    private var anchor: FoundMoment.ID?

    private let store = ClipStore()
    @ObservationIgnored private lazy var thumbnails = ThumbnailLoader(store: store)

    private static let knownCardsKey = "knownCards"

    var current: Source? {
        sources.first { $0.id == currentID } ?? sources.first
    }

    // MARK: Finding sources

    /// Lists connected cards now, and again whenever one is plugged in or removed.
    func watchForCards() {
        refreshCards()
        #if os(macOS)
        for name in [
            NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
            NSWorkspace.didRenameVolumeNotification,
        ] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshCards() }
            }
        }
        #endif
    }

    private func refreshCards() {
        #if os(macOS)
        let volumes = Self.externalVolumes()
        sources.removeAll { source in source.isCard && !volumes.contains { $0.url == source.url } }
        let known = UserDefaults.standard.array(forKey: Self.knownCardsKey) as? [Data] ?? []
        let opened = known.compactMap { data in FootageAccess.open(data).map { (url: $0, bookmark: data) } }
        for volume in volumes where !sources.contains(where: { $0.url == volume.url }) {
            var source = Source(id: UUID(), name: volume.name, url: volume.url, isCard: true, state: .needsAccess)
            if let match = opened.first(where: { $0.url.standardizedFileURL == volume.url.standardizedFileURL }) {
                source.root = FootageRoot(id: source.id, name: volume.name, bookmark: match.bookmark)
                source.state = .scanning
            }
            sources.append(source)
            if source.root != nil { scan(source.id) }
        }
        #endif
    }

    #if os(macOS)
    private static func externalVolumes() -> [(name: String, url: URL)] {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeIsLocalKey, .volumeIsInternalKey, .volumeIsRemovableKey, .volumeIsEjectableKey,
        ]
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes) ?? []
        return volumes.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys), values.volumeIsLocal == true else { return nil }
            // A built-in card slot reports as internal, but its cards are still removable.
            let isExternal = values.volumeIsInternal == false || values.volumeIsRemovable == true
                || values.volumeIsEjectable == true
            return isExternal ? (values.volumeName ?? url.lastPathComponent, url) : nil
        }
    }
    #endif

    /// Opens a card, folder or clips the user picked or dropped.
    func open(_ urls: [URL]) {
        for url in urls {
            _ = url.startAccessingSecurityScopedResource()
            guard let bookmark = try? FootageAccess.bookmark(for: url) else { continue }
            let existing = sources.firstIndex { $0.url.standardizedFileURL == url.standardizedFileURL }
            let index = existing ?? sources.endIndex
            if existing == nil {
                sources.append(Source(
                    id: UUID(), name: url.lastPathComponent, url: url, isCard: false, state: .scanning))
            }
            sources[index].root = FootageRoot(id: sources[index].id, name: sources[index].name, bookmark: bookmark)
            sources[index].state = .scanning
            if sources[index].isCard {
                let known = UserDefaults.standard.array(forKey: Self.knownCardsKey) as? [Data] ?? []
                UserDefaults.standard.set(Array(([bookmark] + known).prefix(10)), forKey: Self.knownCardsKey)
            }
            currentID = sources[index].id
            scan(sources[index].id)
        }
    }

    private func scan(_ id: Source.ID) {
        guard let url = sources.first(where: { $0.id == id })?.url else { return }
        Task {
            let clips = try? await FootageScanner.scan(url, rootID: id)
            guard let index = sources.firstIndex(where: { $0.id == id }) else { return }
            guard let clips else {
                sources[index].state = sources[index].isCard ? .needsAccess : .failed
                return
            }
            let days = FootageLibrary.organize(clips)
            sources[index].state = .ready(days)
            // The latest day is the most likely reason the card was just plugged in.
            let latest = days.first?.moments ?? []
            let driving = latest.filter { !$0.isParking }
            sources[index].selected = Set((driving.isEmpty ? latest : driving).map(\.id))
            if current?.days.isEmpty ?? true, !days.isEmpty { currentID = id }
        }
    }

    func thumbnail(for clip: FoundClip) async -> CGImage? {
        guard let url = sources.first(where: { $0.id == clip.location.rootID })?.url else { return nil }
        await store.setRoot(clip.location.rootID, url: url)
        return await thumbnails.thumbnail(at: clip.location, second: 1)
    }

    // MARK: Selection

    func setSelected(_ moments: [FoundMoment], _ isSelected: Bool) {
        guard let index = sources.firstIndex(where: { $0.id == current?.id }) else { return }
        let ids = moments.map(\.id)
        if isSelected { sources[index].selected.formUnion(ids) } else { sources[index].selected.subtract(ids) }
        anchor = ids.first
    }

    /// Selects everything from the last clicked clip to this one.
    func extendSelection(to moment: FoundMoment) {
        guard let source = current, let anchor else { return setSelected([moment], true) }
        let range = min(anchor, moment.id)...max(anchor, moment.id)
        setSelected(source.days.flatMap(\.moments).filter { range.contains($0.id) }, true)
    }
}
