import AVFoundation
import DashcamCore
import DashcamMedia
import Foundation

/// The edit in progress, with its preview player. There is one at a time and it saves itself.
@Observable
final class EditorModel {
    private(set) var project = Project()
    private(set) var plan = RenderPlan(project: Project())
    /// Position on the timeline, in frames. The segment under it is the one the controls change.
    private(set) var playhead = 0
    private(set) var currentSegmentID: Segment.ID?
    private(set) var isPlaying = false
    /// Cards or folders this edit needs that aren't connected.
    private(set) var missingRoots: [FootageRoot] = []
    private(set) var importProgress: Double?
    /// A short, non-blocking message shown in the editor.
    private(set) var notice: String?
    /// The edit as it looks during a drag or while typing, before it's kept.
    private(set) var draft: Project?
    private(set) var draftPlan: RenderPlan?
    /// The text being typed. Plain keys must not be shortcuts meanwhile.
    private(set) var editingTextID: Annotation.ID?
    private(set) var rendering: Rendering?

    let player = AVPlayer()
    let thumbnails: ThumbnailLoader
    @ObservationIgnored var undoManager: UndoManager?

    private let store: ClipStore
    @ObservationIgnored private var loadedMedia: Rendering.MediaLayout?
    @ObservationIgnored private var rebuild: Task<Void, Never>?
    @ObservationIgnored private var save: Task<Void, Never>?
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var wantsAnotherSeek = false

    private static let previewSize = CGSize(width: 1920, height: 1080)
    private static let folder = URL.applicationSupportDirectory.appending(path: "Dashcam Stitcher")
    private static let file = folder.appending(path: "Current Edit.json")

    init() {
        store = ClipStore()
        thumbnails = ThumbnailLoader(store: store)
        player.actionAtItemEnd = .pause
        player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.playerMoved(to: time) }
        }
        NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.playerReachedEnd() }
        }
    }

    var currentSegment: Segment? {
        project.segments.first { $0.id == currentSegmentID }
    }

    /// The segment as shown in the preview, including changes that aren't kept yet.
    var shownSegment: Segment? {
        (draft ?? project).segments.first { $0.id == currentSegmentID }
    }

    /// What the preview shows at the playhead.
    var shownSlice: RenderPlan.Slice? {
        let plan = draftPlan ?? plan
        let frame = min(plan.outputFrame(timelineFrame: playhead), plan.frameCount - 1)
        return plan.slices.first { frame < $0.outputEnd }
    }

    var isOffline: Bool { !missingRoots.isEmpty }

    // MARK: Opening and saving

    func restore() async {
        guard project.isEmpty, let data = try? Data(contentsOf: Self.file),
              let saved = try? JSONDecoder().decode(Project.self, from: data)
        else { return }
        apply(saved)
        await reconnect()
    }

    /// Looks for this edit's footage again, such as after a card is plugged in.
    func reconnect() async {
        var missing: [FootageRoot] = []
        for root in project.roots {
            let url = FootageAccess.open(root.bookmark)
            await store.setRoot(root.id, url: url)
            if url == nil { missing.append(root) }
        }
        missingRoots = missing
        if missing.isEmpty { refreshPlayer() } else { unloadPlayer() }
    }

    /// Uses a card or folder the user picked in place of a missing one.
    func reconnect(_ root: FootageRoot, at url: URL) async {
        _ = url.startAccessingSecurityScopedResource()
        guard let bookmark = try? FootageAccess.bookmark(for: url) else { return }
        project.replaceBookmark(rootID: root.id, with: bookmark)
        scheduleSave()
        await reconnect()
    }

    func add(_ found: [FoundMoment], from root: FootageRoot) async {
        importProgress = 0
        defer { importProgress = nil }
        await store.setRoot(root.id, url: FootageAccess.open(root.bookmark))
        let result = try? await store.inspect(found) { progress in
            Task { @MainActor in if self.importProgress != nil { self.importProgress = progress } }
        }
        guard let result, !result.moments.isEmpty else {
            show("Those clips couldn’t be read.")
            return
        }
        let wasEmpty = project.isEmpty
        edit("Add Footage") { $0.add(result.moments, roots: [root]) }
        if wasEmpty { undoManager?.removeAllActions() }
        if result.unreadable > 0 {
            show("\(result.unreadable) damaged \(result.unreadable == 1 ? "clip was" : "clips were") left out.")
        }
    }

    func startOver() {
        apply(Project())
        missingRoots = []
        undoManager?.removeAllActions()
        save?.cancel()
        try? FileManager.default.removeItem(at: Self.file)
    }

    private func scheduleSave() {
        save?.cancel()
        let project = project
        save = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try? JSONEncoder().encode(project).write(to: Self.file, options: .atomic)
        }
    }

    private func show(_ message: String) {
        notice = message
        Task {
            try? await Task.sleep(for: .seconds(6))
            if notice == message { notice = nil }
        }
    }

    // MARK: Editing

    private func edit(_ name: String, _ change: (inout Project) -> Void) {
        finishEditingText()
        var changed = project
        change(&changed)
        guard changed != project else { return }
        registerUndo(name)
        apply(changed)
        scheduleSave()
    }

    private func registerUndo(_ name: String) {
        let previous = project
        let previousPlayhead = playhead
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.registerUndo(name)
                model.apply(previous)
                model.move(to: previousPlayhead)
                model.scheduleSave()
            }
        }
        undoManager?.setActionName(name)
    }

    private func apply(_ changed: Project) {
        project = changed
        plan = RenderPlan(project: changed)
        draft = nil
        draftPlan = nil
        setPlayhead(playhead)
        if currentSegment?.settings.annotations.contains(where: { $0.id == editingTextID }) != true { editingTextID = nil }
        refreshPlayer()
    }

    var canSplit: Bool { project.canSplit(at: playhead) }

    func split() {
        edit("Split") { $0.split(at: playhead) }
    }

    func duplicate() {
        guard let id = currentSegmentID else { return }
        var copy: Segment.ID?
        edit("Duplicate") { copy = $0.duplicate(id) }
        if let index = project.segments.firstIndex(where: { $0.id == copy }) {
            move(to: project.start(ofSegmentAt: index))
        }
    }

    func deleteSegment() {
        guard let id = currentSegmentID, project.segments.count > 1 else { return }
        let index = project.segments.firstIndex { $0.id == id } ?? 0
        edit("Delete") { $0.remove(id) }
        move(to: project.start(ofSegmentAt: min(index, project.segments.count - 1)))
    }

    func updateSettings(_ name: String, _ change: (inout SegmentSettings) -> Void) {
        guard let id = currentSegmentID else { return }
        edit(name) { $0.update(id, change) }
    }

    /// Shows a change live, without filling the undo history. Each one replaces the last.
    private func preview(_ change: (inout Project) -> Void) {
        var changed = project
        change(&changed)
        let plan = RenderPlan(project: changed)
        draft = changed
        draftPlan = plan
        applyLayout(plan: plan)
    }

    private func previewSettings(_ change: (inout SegmentSettings) -> Void) {
        guard let id = currentSegmentID else { return }
        preview { $0.update(id, change) }
    }

    /// Makes the change being shown permanent, as one undoable step.
    func keepDraft(_ name: String) {
        guard let changed = draft else { return }
        draft = nil
        draftPlan = nil
        if changed == project { applyLayout(plan: plan) } else { edit(name) { $0 = changed } }
    }

    func dragMini(to frame: MiniFrame) {
        previewSettings { $0.mini = frame }
    }

    func finishDraggingMini() {
        guard let frame = shownSegment?.settings.mini, draft != nil else { return }
        dragMini(to: frame.snappedToCorner())
        keepDraft("Move Mini View")
    }

    // MARK: Blurs, blocks and text

    func toggleStampBlur() {
        edit(project.stampBlur.isOn ? "Turn Off Stamp Blur" : "Blur Stamp") { $0.stampBlur.isOn.toggle() }
    }

    func dragStampBlur(of camera: Camera, to region: Region) {
        preview { $0.stampBlur.adjusted[camera] = region }
    }

    /// Puts every camera's blur back over its stamp.
    func resetStampBlur() {
        edit("Reset Stamp Blur") { $0.stampBlur.adjusted = [:] }
    }

    func addAnnotation(_ kind: Annotation.Kind) {
        guard let count = currentSegment?.settings.annotations.count else { return }
        pause()
        // Each one starts a little lower, so a new one never hides the last.
        let shift = Double(count % 5) * 0.05
        let region = switch kind {
        case .text: Region(x: 0.3, y: 0.08 + shift, width: 0.4, height: 0.12)
        case .blur, .block: Region(x: 0.4 + shift, y: 0.35 + shift, width: 0.2, height: 0.2)
        }
        let annotation = Annotation(kind: kind, region: region)
        updateSettings("Add \(kind.name)") { $0.annotations.append(annotation) }
        if case .text = kind { editingTextID = annotation.id }
    }

    func previewAnnotation(_ id: Annotation.ID, _ change: (inout Annotation) -> Void) {
        previewSettings { settings in
            guard let index = settings.annotations.firstIndex(where: { $0.id == id }) else { return }
            change(&settings.annotations[index])
        }
    }

    func editText(_ id: Annotation.ID) {
        finishEditingText()
        editingTextID = id
    }

    /// Keeps what was typed. Also runs before anything else changes, so typing is never lost.
    func finishEditingText() {
        guard let id = editingTextID else { return }
        editingTextID = nil
        let text = shownSegment?.settings.annotations.first { $0.id == id }
        if case .text(let words)? = text?.kind, words.allSatisfy(\.isWhitespace) {
            // Blank text would leave nothing but an outline.
            previewSettings { $0.annotations.removeAll { $0.id == id } }
        }
        keepDraft("Edit Text")
    }

    func removeAnnotation(_ annotation: Annotation) {
        updateSettings("Remove \(annotation.kind.name)") { $0.annotations.removeAll { $0.id == annotation.id } }
    }

    // MARK: Playback

    func togglePlayback() {
        isPlaying ? pause() : play()
    }

    func play() {
        guard player.currentItem != nil, plan.frameCount > 0 else { return }
        finishEditingText()
        if plan.outputFrame(timelineFrame: playhead) >= plan.frameCount - 1 { setPlayhead(0) }
        isPlaying = true
        seek()
        player.play()
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        player.pause()
        seek()
    }

    func move(to frame: Int) {
        finishEditingText()
        setPlayhead(frame)
        seek()
    }

    func step(by frames: Int) {
        pause()
        move(to: playhead + frames)
    }

    /// Goes to the next or previous edge between segments.
    func jump(forward: Bool) {
        let edges = project.segments.indices.map(project.start(ofSegmentAt:)) + [project.frameCount]
        let target = forward ? edges.first { $0 > playhead } : edges.last { $0 < playhead }
        if let target { move(to: target) }
    }

    private func setPlayhead(_ frame: Int) {
        let clamped = min(max(frame, 0), project.frameCount)
        if clamped != playhead { playhead = clamped }
        let id = project.segmentIndex(at: clamped).map { project.segments[$0].id }
        if id != currentSegmentID { currentSegmentID = id }
    }

    private func playerMoved(to time: CMTime) {
        guard isPlaying, !isSeeking else { return }
        setPlayhead(plan.timelineFrame(outputFrame: Int((time.seconds * Double(Frames.perSecond)).rounded())))
    }

    private func playerReachedEnd() {
        guard isPlaying else { return }
        isPlaying = false
        setPlayhead(project.frameCount)
    }

    /// Shows the frame at the playhead. While one seek runs, later ones collapse into a single follow-up.
    private func seek() {
        guard player.currentItem != nil, plan.frameCount > 0 else { return }
        guard !isSeeking else { wantsAnotherSeek = true; return }
        isSeeking = true
        let frame = min(plan.outputFrame(timelineFrame: playhead), plan.frameCount - 1)
        let time = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(Frames.perSecond))
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSeeking = false
                if self.wantsAnotherSeek {
                    self.wantsAnotherSeek = false
                    self.seek()
                }
            }
        }
    }

    // MARK: Player contents

    private func refreshPlayer() {
        guard !isOffline else { return }
        guard plan.frameCount > 0 else { return unloadPlayer() }
        let media = Rendering.MediaLayout(plan: plan)
        if media == loadedMedia {
            rebuild?.cancel()
            applyLayout(plan: plan)
            return
        }
        rebuild?.cancel()
        rebuild = Task {
            let project = project
            do {
                let new = try await Rendering.make(media: media, project: project, store: store)
                guard !Task.isCancelled else { return }
                rendering = new
                loadedMedia = media
                let item = AVPlayerItem(asset: new.asset)
                item.videoComposition = new.videoComposition(plan: plan, renderSize: Self.previewSize)
                item.audioMix = new.audioMix(plan: plan)
                player.replaceCurrentItem(with: item)
                isSeeking = false
                seek()
                if isPlaying { player.play() }
            } catch {
                guard !Task.isCancelled else { return }
                // The usual cause is the card being pulled out.
                unloadPlayer()
                await findMissingRoots()
            }
        }
    }

    private func applyLayout(plan: RenderPlan) {
        guard let rendering, let item = player.currentItem else { return }
        item.videoComposition = rendering.videoComposition(plan: plan, renderSize: Self.previewSize)
        item.audioMix = rendering.audioMix(plan: plan)
        seek()
    }

    private func unloadPlayer() {
        rebuild?.cancel()
        isPlaying = false
        isSeeking = false
        player.replaceCurrentItem(with: nil)
        rendering = nil
        loadedMedia = nil
    }

    /// Checks the footage is still there, without reloading anything when it is.
    func findMissingRoots() async {
        let missing = project.roots.filter { FootageAccess.open($0.bookmark) == nil }
        if missing.isEmpty, isOffline {
            await reconnect()
        } else if !missing.isEmpty {
            missingRoots = missing
            for root in missing { await store.setRoot(root.id, url: nil) }
            unloadPlayer()
        }
    }
}

extension Annotation.Kind {
    var name: String {
        switch self {
        case .blur: "Blur"
        case .block: "Block"
        case .text: "Text"
        }
    }
}
