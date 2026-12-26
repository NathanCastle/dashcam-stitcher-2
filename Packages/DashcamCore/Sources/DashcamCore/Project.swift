import Foundation

/// All edit positions are whole frames at the output rate, so no edit can land between frames.
public enum Frames {
    public static let perSecond = 30

    /// Rounds down, tolerating durations stored as rounded decimals.
    public static func count(seconds: Double) -> Int {
        Int((seconds * Double(perSecond) + 0.01).rounded(.down))
    }

    public static func seconds(_ frames: Int) -> Double {
        Double(frames) / Double(perSecond)
    }
}

/// A clip whose media has been inspected.
public struct Clip: Codable, Hashable, Sendable {
    public let location: ClipLocation
    public let frameCount: Int
    public let hasAudio: Bool
    /// Frames between the moment's start and this camera's first picture.
    public let delay: Int

    public init(location: ClipLocation, frameCount: Int, hasAudio: Bool, delay: Int = 0) {
        self.location = location
        self.frameCount = frameCount
        self.hasAudio = hasAudio
        self.delay = delay
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        location = try container.decode(ClipLocation.self, forKey: .location)
        frameCount = try container.decode(Int.self, forKey: .frameCount)
        hasAudio = try container.decode(Bool.self, forKey: .hasAudio)
        // Edits saved before late cameras were lined up don't have it.
        delay = try container.decodeIfPresent(Int.self, forKey: .delay) ?? 0
    }

    /// The first frame after the clip, counted from the moment's start.
    public var end: Int { delay + frameCount }
}

/// Imported footage from one starting moment, with at least one camera present.
public struct Moment: Codable, Hashable, Sendable {
    public let start: Date
    public let utcOffset: Int
    public let clips: [Camera: Clip]

    public init(start: Date, utcOffset: Int, clips: [Camera: Clip]) {
        self.start = start
        self.utcOffset = utcOffset
        self.clips = clips
    }

    public var frameCount: Int { clips.values.map(\.end).max() ?? 0 }

    /// The cameras with a picture at a frame, counted from the moment's start.
    public func cameras(at offset: Int) -> Set<Camera> {
        Set(clips.filter { $0.value.delay <= offset && offset < $0.value.end }.keys)
    }
}

/// Position and size of the mini view, as fractions of the frame.
public struct MiniFrame: Codable, Hashable, Sendable {
    public private(set) var x: Double
    public private(set) var y: Double
    /// Width as a fraction of the frame. Height uses the same fraction because both are 16:9.
    public private(set) var scale: Double

    public static let margin = 0.0125
    public static let scaleRange = 0.15...0.5
    public static let standard = MiniFrame(x: 1, y: 1, scale: 0.29)

    /// Values are clamped so the mini view always stays inside the frame.
    public init(x: Double, y: Double, scale: Double) {
        let scale = min(max(scale, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
        let limit = 1 - scale - Self.margin
        self.scale = scale
        self.x = min(max(x, Self.margin), limit)
        self.y = min(max(y, Self.margin), limit)
    }

    /// Jumps to a corner when released close to one.
    public func snappedToCorner(within distance: Double = 0.04) -> MiniFrame {
        let limit = 1 - scale - Self.margin
        func snap(_ value: Double) -> Double {
            if value - Self.margin < distance { return Self.margin }
            if limit - value < distance { return limit }
            return value
        }
        let snapped = MiniFrame(x: snap(x), y: snap(y), scale: scale)
        let isCorner = [Self.margin, limit].contains(snapped.x) && [Self.margin, limit].contains(snapped.y)
        return isCorner ? snapped : self
    }
}

public enum AudioChoice: Codable, Hashable, Sendable {
    case camera(Camera)
    case muted

    public var camera: Camera? {
        if case .camera(let camera) = self { camera } else { nil }
    }

    // Saved as "cameraA", "cameraFront" or "muted".
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        if text == "muted" {
            self = .muted
        } else if text.hasPrefix("camera"), let camera = Camera(rawValue: String(text.dropFirst(6))) {
            self = .camera(camera)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown sound choice \(text)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(camera.map { "camera\($0.rawValue)" } ?? "muted")
    }
}

/// How a segment looks and sounds.
public struct SegmentSettings: Codable, Hashable, Sendable {
    public var fullscreen: Camera
    public var showsMini = false
    /// The camera in the mini view. Nil means the first one that isn't fullscreen.
    public var miniCamera: Camera?
    public var mini: MiniFrame = .standard
    public var audio: AudioChoice
    /// Hidden segments stay on the timeline but are left out of the video.
    public var isHidden = false
    /// Drawn in order, so later ones are on top.
    public var annotations: [Annotation] = []

    /// Starts with one camera's picture and sound.
    public init(fullscreen: Camera = .a, showsMini: Bool = false) {
        self.fullscreen = fullscreen
        self.showsMini = showsMini
        audio = .camera(fullscreen)
    }

    /// The camera for the mini view, out of those the edit uses. Ignores whether it's showing.
    public func miniCamera(from cameras: [Camera]) -> Camera? {
        if let miniCamera, miniCamera != fullscreen, cameras.contains(miniCamera) { return miniCamera }
        return cameras.first { $0 != fullscreen }
    }

    /// Which cameras are in the picture where only some have footage. Another camera fills in for a missing one.
    public func picture(available: Set<Camera>, cameras: [Camera]) -> (fullscreen: Camera, mini: Camera?)? {
        guard let main = available.contains(fullscreen) ? fullscreen : available.min() else { return nil }
        guard showsMini, let mini = miniCamera(from: cameras), mini != main, available.contains(mini)
        else { return (main, nil) }
        return (main, mini)
    }
}

/// One use of a range of footage. Two segments can use the same range with different settings.
public struct Segment: Codable, Hashable, Identifiable, Sendable {
    public internal(set) var id: UUID
    /// The first frame, counted along all imported footage laid end to end.
    public internal(set) var sourceStart: Int
    public internal(set) var frameCount: Int
    public var settings: SegmentSettings

    public init(id: UUID = UUID(), sourceStart: Int, frameCount: Int, settings: SegmentSettings = .init()) {
        self.id = id
        self.sourceStart = sourceStart
        self.frameCount = frameCount
        self.settings = settings
    }
}

public struct Project: Codable, Hashable, Sendable {
    public private(set) var roots: [FootageRoot] = []
    /// Append-only, so segments' source positions stay valid when footage is added.
    public private(set) var moments: [Moment] = []
    public private(set) var segments: [Segment] = []
    public var stampRemoval = StampRemoval()
    public var enhancement = Enhancement()
    public var straightening = Straightening()
    public var noiseReduction = NoiseReduction()

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case roots, moments, segments, enhancement, straightening, noiseReduction
        /// Named before cropping was an option.
        case stampRemoval = "stampBlur"
    }

    public var isEmpty: Bool { segments.isEmpty }
    /// Every camera with footage, in display order.
    public var cameras: [Camera] { Set(moments.flatMap(\.clips.keys)).sorted() }
    public var frameCount: Int { segments.reduce(0) { $0 + $1.frameCount } }
    public var visibleFrameCount: Int { segments.reduce(0) { $0 + ($1.settings.isHidden ? 0 : $1.frameCount) } }

    // MARK: Footage

    /// Adds footage, with one new segment per unbroken drive, placed in recording order.
    public mutating func add(_ newMoments: [Moment], roots newRoots: [FootageRoot]) {
        let known = Set(moments.map(\.start))
        let added = newMoments.filter { $0.frameCount > 0 && !known.contains($0.start) }.sorted { $0.start < $1.start }
        guard !added.isEmpty else { return }
        let usedRoots = Set(added.flatMap { $0.clips.values.map(\.location.rootID) })
        roots += newRoots.filter { root in usedRoots.contains(root.id) && !roots.contains { $0.id == root.id } }

        var position = moments.reduce(0) { $0 + $1.frameCount }
        var previousEnd: Date?
        var fresh: [Segment] = []
        var driveCameras: [Set<Camera>] = []
        for moment in added {
            if let previousEnd, moment.start.timeIntervalSince(previousEnd) <= FootageLibrary.driveGapTolerance {
                fresh[fresh.count - 1].frameCount += moment.frameCount
            } else {
                fresh.append(Segment(sourceStart: position, frameCount: moment.frameCount))
                driveCameras.append([])
            }
            driveCameras[fresh.count - 1].formUnion(moment.clips.keys)
            position += moment.frameCount
            previousEnd = moment.start.addingTimeInterval(Frames.seconds(moment.frameCount))
        }
        moments += added
        for (index, cameras) in driveCameras.enumerated() {
            if let first = cameras.min() { fresh[index].settings = SegmentSettings(fullscreen: first) }
        }

        for segment in fresh {
            guard let date = captureDate(sourceFrame: segment.sourceStart) else { continue }
            let index = segments.firstIndex { existing in
                captureDate(sourceFrame: existing.sourceStart).map { $0 > date } ?? false
            }
            segments.insert(segment, at: index ?? segments.endIndex)
        }
    }

    /// Points a root at the same footage after it has been found again.
    public mutating func replaceBookmark(rootID: UUID, with bookmark: Data) {
        guard let index = roots.firstIndex(where: { $0.id == rootID }) else { return }
        roots[index] = FootageRoot(id: rootID, name: roots[index].name, bookmark: bookmark)
    }

    /// The moment containing a source frame, and the offset into it.
    public func moment(atSourceFrame frame: Int) -> (index: Int, offset: Int)? {
        guard frame >= 0 else { return nil }
        var start = 0
        for (index, moment) in moments.enumerated() {
            if frame < start + moment.frameCount { return (index, frame - start) }
            start += moment.frameCount
        }
        return nil
    }

    /// Where a camera's stamp is in its picture.
    public func stampRegion(for camera: Camera, in moment: Moment) -> Region? {
        filename(of: camera, in: moment).map { stampRemoval.region(for: camera, filename: $0) }
    }

    /// The lens a camera's picture was taken with, if it's one this app knows.
    public func lens(of camera: Camera, in moment: Moment) -> Lens? {
        filename(of: camera, in: moment).flatMap { Lens.known(for: camera, filename: $0) }
    }

    /// Whether straightening would change any of the footage.
    public var canStraighten: Bool {
        moments.contains { moment in moment.clips.keys.contains { lens(of: $0, in: moment) != nil } }
    }

    private func filename(of camera: Camera, in moment: Moment) -> String? {
        guard let location = moment.clips[camera]?.location else { return nil }
        // A clip opened by itself has no path, but its root has the file's name.
        return location.path.isEmpty
            ? roots.first { $0.id == location.rootID }?.name ?? ""
            : location.path.split(separator: "/").last.map(String.init) ?? ""
    }

    private func captureDate(sourceFrame: Int) -> Date? {
        moment(atSourceFrame: sourceFrame).map {
            moments[$0.index].start.addingTimeInterval(Frames.seconds($0.offset))
        }
    }

    // MARK: Editing

    public func start(ofSegmentAt index: Int) -> Int {
        segments[..<index].reduce(0) { $0 + $1.frameCount }
    }

    /// The segment under a timeline frame. The very end belongs to the last segment.
    public func segmentIndex(at frame: Int) -> Int? {
        var start = 0
        for (index, segment) in segments.enumerated() {
            if frame < start + segment.frameCount { return index }
            start += segment.frameCount
        }
        return segments.indices.last
    }

    public func canSplit(at frame: Int) -> Bool {
        guard let index = segmentIndex(at: frame) else { return false }
        let offset = frame - start(ofSegmentAt: index)
        return offset > 0 && offset < segments[index].frameCount
    }

    /// Returns the ID of the part after the split.
    @discardableResult
    public mutating func split(at frame: Int) -> UUID? {
        guard canSplit(at: frame), let index = segmentIndex(at: frame) else { return nil }
        let offset = frame - start(ofSegmentAt: index)
        var second = segments[index]
        second.id = UUID()
        second.sourceStart += offset
        second.frameCount -= offset
        segments[index].frameCount = offset
        segments.insert(second, at: index + 1)
        return second.id
    }

    /// Whether a segment and the next one are a single recording that was split.
    private func isSplit(after index: Int) -> Bool {
        guard segments.indices.contains(index), segments.indices.contains(index + 1) else { return false }
        let cut = segments[index + 1].sourceStart
        guard segments[index].sourceStart + segments[index].frameCount == cut,
              let before = moment(atSourceFrame: cut - 1), let after = moment(atSourceFrame: cut)
        else { return false }
        // Separate drives can be stored next to each other, but nobody split them.
        let end = moments[before.index].start.addingTimeInterval(Frames.seconds(before.offset + 1))
        let start = moments[after.index].start.addingTimeInterval(Frames.seconds(after.offset))
        return start.timeIntervalSince(end) <= FootageLibrary.driveGapTolerance
    }

    /// The first of the two segments to merge: those at the closest removable cut on either side of the
    /// segment under a timeline frame.
    private func mergeIndex(near frame: Int) -> Int? {
        guard let index = segmentIndex(at: frame) else { return nil }
        let start = start(ofSegmentAt: index)
        let toStart = frame - start, toEnd = start + segments[index].frameCount - frame
        return (toStart <= toEnd ? [index - 1, index] : [index, index - 1]).first(where: isSplit)
    }

    public func canMerge(near frame: Int) -> Bool { mergeIndex(near: frame) != nil }

    /// Undoes a split, even long after it was made. The segment under the frame decides the settings.
    /// The other one's annotations are kept too, so merging never uncovers something that was blurred.
    public mutating func merge(near frame: Int) {
        guard let first = mergeIndex(near: frame), let current = segmentIndex(at: frame) else { return }
        let other = current == first ? first + 1 : first
        var merged = segments[current]
        merged.sourceStart = segments[first].sourceStart
        merged.frameCount = segments[first].frameCount + segments[first + 1].frameCount
        // Splitting copies annotations, so most are in both. Copies that no longer match are both kept.
        for var annotation in segments[other].settings.annotations
        where !merged.settings.annotations.contains(annotation) {
            if merged.settings.annotations.contains(where: { $0.id == annotation.id }) {
                annotation = Annotation(kind: annotation.kind, region: annotation.region)
            }
            merged.settings.annotations.append(annotation)
        }
        segments.replaceSubrange(first...first + 1, with: [merged])
    }

    // MARK: Sound

    /// The sound a segment starts with: its first camera's, like newly added footage.
    private func usualSound(of segment: Segment) -> AudioChoice {
        var start = 0
        var cameras: Set<Camera> = []
        for moment in moments {
            let end = start + moment.frameCount
            if start < segment.sourceStart + segment.frameCount, end > segment.sourceStart { cameras.formUnion(moment.clips.keys) }
            start = end
        }
        return .camera(cameras.min() ?? segment.settings.fullscreen)
    }

    /// Mutes a segment, or gives it back its usual sound.
    public mutating func toggleSound(of id: UUID) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        segments[index].settings.audio = segments[index].settings.audio == .muted ? usualSound(of: segments[index]) : .muted
    }

    /// Mutes one spoken line by cutting it out into its own segment. Doing it again brings the sound back, and joins
    /// the pieces up again where nothing else about them differs.
    public mutating func toggleSound(of line: TranscriptEntry) {
        guard let id = isolate(line.sourceRange, in: line.segmentID),
              let index = segments.firstIndex(where: { $0.id == id }) else { return }
        guard segments[index].settings.audio == .muted else { segments[index].settings.audio = .muted; return }
        segments[index].settings.audio = usualSound(of: segments[index])

        // The first neighbour to join decides the sound. After that, the other one's has to match too.
        var place = index
        var hasJoined = false
        for first in [index - 1, index] {
            let first = hasJoined ? place : first
            guard isSplit(after: first) else { continue }
            let other = first == place ? first + 1 : first
            var settings = segments[place].settings
            if !hasJoined { settings.audio = segments[other].settings.audio }
            guard segments[other].settings.audio != .muted, settings == segments[other].settings else { continue }
            segments[first].frameCount += segments[first + 1].frameCount
            segments[first].settings = settings
            segments.remove(at: first + 1)
            (place, hasJoined) = (first, true)
        }
    }

    /// Splits around a stretch of a segment's footage, and gives the ID of the part that holds it.
    private mutating func isolate(_ footage: Range<Int>, in id: UUID) -> UUID? {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return nil }
        let segment = segments[index]
        // Slivers too short to notice would only clutter the timeline.
        let shortest = Frames.perSecond / 5
        var low = footage.lowerBound - segment.sourceStart, high = footage.upperBound - segment.sourceStart
        if low < shortest { low = 0 }
        if high > segment.frameCount - shortest { high = segment.frameCount }
        guard low < high else { return nil }
        let start = start(ofSegmentAt: index)
        split(at: start + high)
        return split(at: start + low) ?? id
    }

    /// Repeats a segment's footage right after it. The copy's settings are independent from then on.
    @discardableResult
    public mutating func duplicate(_ id: UUID) -> UUID? {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = segments[index]
        copy.id = UUID()
        segments.insert(copy, at: index + 1)
        return copy.id
    }

    public mutating func remove(_ id: UUID) {
        segments.removeAll { $0.id == id }
    }

    public mutating func update(_ id: UUID, _ change: (inout SegmentSettings) -> Void) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        change(&segments[index].settings)
    }

    /// Gives every later segment the same cameras, mini view and sound as this one. Hiding and annotations stay
    /// as they are: they belong to particular footage, and replacing a blur could uncover something.
    /// Returns how many segments changed.
    @discardableResult
    public mutating func applySettingsToLaterSegments(from id: UUID) -> Int {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return 0 }
        let source = segments[index].settings
        var changed = 0
        for later in segments.indices[(index + 1)...] {
            var settings = source
            settings.isHidden = segments[later].settings.isHidden
            settings.annotations = segments[later].settings.annotations
            if settings != segments[later].settings { changed += 1 }
            segments[later].settings = settings
        }
        return changed
    }

    /// The time on the camera's clock at a timeline frame, as a UTC-based date to format with GMT.
    public func cameraClock(at frame: Int) -> Date? {
        guard let index = segmentIndex(at: frame) else { return nil }
        let offset = min(frame - start(ofSegmentAt: index), segments[index].frameCount - 1)
        guard let place = moment(atSourceFrame: segments[index].sourceStart + offset) else { return nil }
        let moment = moments[place.index]
        return moment.start.addingTimeInterval(Double(moment.utcOffset) + Frames.seconds(place.offset))
    }
}
