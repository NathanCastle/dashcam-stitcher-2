import Foundation

/// What was found in one clip.
public struct ClipAction: Codable, Hashable, Sendable {
    /// Seconds between movement scores.
    public static let step = 0.5
    /// Seconds between looks for water.
    public static let waterStep = 5.0

    /// How much the vehicle was thrown about, from 0 to 1, every `step`.
    public var movement: [Double]
    /// Seconds from the clip's start to each `waterStep` with water in it. Nil until it's been looked for.
    public var water: [Double]?

    public init(movement: [Double], water: [Double]? = nil) {
        self.movement = movement
        self.water = water
    }
}

/// How the picture moved since the sample before.
public struct CameraMotion: Hashable, Sendable {
    /// Degrees.
    public var roll: Double
    public var pitch: Double

    public init(roll: Double, pitch: Double) {
        self.roll = roll
        self.pitch = pitch
    }

    /// Nil where the picture couldn't be followed.
    public static let samplesPerSecond = 10

    /// Turns small movements into a score for how much the vehicle rocked around each moment.
    ///
    /// The camera is fixed to the vehicle, so when the vehicle leans, the whole picture turns. On a road, passing
    /// scenery looks much the same, so only slow driving counts. `speed` is in metres per second, or nil if unknown.
    public static func scores(_ motion: [CameraMotion?], speed: (Double) -> Double?) -> [Double] {
        let roll = angles(motion.map { $0?.roll }, memory: 5)
        // Driving forwards also shifts the picture up and down a little, so slow changes in pitch mean less.
        let pitch = angles(motion.map { $0?.pitch }, memory: 1.5)
        let stride = Int(ClipAction.step * Double(samplesPerSecond))
        let reach = samplesPerSecond * 3 / 2
        return Swift.stride(from: 0, to: motion.count, by: stride).map { index in
            let range = max(0, index - reach)...min(motion.count - 1, index + reach)
            func swing(_ angles: [Double]) -> Double { (angles[range].max() ?? 0) - (angles[range].min() ?? 0) }
            let movement = (hypot(swing(roll), swing(pitch)) - calm) / (wild - calm)
            return min(max(movement, 0), 1) * weight(speed: speed(Double(index) / Double(samplesPerSecond)))
        }
    }

    /// Swings in degrees that score 0 and 1. Measured on Miofive S1 trail footage.
    private static let calm = 4.0, wild = 18.0
    /// No vehicle moves this far in a tenth of a second. The picture was lost instead.
    private static let limit = 4.0

    /// Adds changes up into an angle that drifts back to level, because small errors add up too.
    private static func angles(_ changes: [Double?], memory: Double) -> [Double] {
        let keep = exp(-1 / (memory * Double(samplesPerSecond)))
        var angle = 0.0
        return changes.map { change in
            angle = angle * keep + (change.map { abs($0) <= limit ? $0 : 0 } ?? 0)
            return angle
        }
    }

    /// Full below about 15 mph, none above about 25.
    public static func weight(speed: Double?) -> Double {
        guard let speed else { return 1 }
        return min(max((11 - speed) / 4, 0), 1)
    }
}

/// A stretch of the timeline and how much is going on in it.
public struct ActionSpan: Hashable, Sendable {
    public let start: Int
    public let end: Int
    public let level: Double
}

/// Everything the action strip shows, placed on the timeline.
public struct ActionTrack: Hashable, Sendable {
    public internal(set) var movement: [ActionSpan] = []
    /// Stretches with water on or beside the trail.
    public internal(set) var water: [Range<Int>] = []
    /// Where each moment worth jumping to starts.
    public internal(set) var moments: [Int] = []

    public init() {}

    public func moment(after frame: Int) -> Int? { moments.first { $0 > frame } }
    public func moment(before frame: Int) -> Int? { moments.last { $0 < frame } }
}

extension Moment {
    /// The clip to watch. Every camera rocks with the vehicle, so one is enough, and the first usually faces forwards.
    public var watchedClip: Clip? {
        (clips[.front] ?? clips.min { $0.key < $1.key }?.value)
    }
}

extension Project {
    /// Movement above this is worth jumping to.
    static let notableLevel = 0.5
    /// Quieter stretches shorter than this, in seconds, don't end a moment.
    static let momentGap = 4.0
    /// Water that's back within this many seconds was probably just missed in between.
    static let waterGap = 10.0
    /// The fewest seconds between moments, so jumping always gets somewhere.
    static let momentSpacing = 5.0

    /// Places what was found on the timeline. Footage used twice shows twice, and removed footage doesn't show.
    public func action(from found: [ClipLocation: ClipAction]) -> ActionTrack {
        var track = ActionTrack()
        var momentStarts: [Int] = []
        var position = 0
        for moment in moments {
            momentStarts.append(position)
            position += moment.frameCount
        }

        var timeline = 0
        for segment in segments {
            let source = segment.sourceStart..<segment.sourceStart + segment.frameCount
            let shift = timeline - segment.sourceStart
            var lastNotable: Int?
            for (moment, start) in zip(moments, momentStarts)
            where start < source.upperBound && start + moment.frameCount > source.lowerBound {
                guard let clip = moment.watchedClip, let action = found[clip.location] else { continue }
                /// The part of a stretch of this clip that's in the segment, on the timeline.
                func place(_ index: Int, step: Double) -> Range<Int>? {
                    let low = start + clip.delay + Frames.count(seconds: Double(index) * step)
                    let high = start + min(clip.delay + Frames.count(seconds: Double(index + 1) * step), clip.end)
                    let range = max(low, source.lowerBound)..<max(low, source.lowerBound, min(high, source.upperBound))
                    return range.isEmpty ? nil : range.lowerBound + shift..<range.upperBound + shift
                }
                for (index, level) in action.movement.enumerated() where level > 0 {
                    guard let range = place(index, step: ClipAction.step) else { continue }
                    track.movement.append(ActionSpan(start: range.lowerBound, end: range.upperBound, level: level))
                    guard level >= Self.notableLevel else { continue }
                    if lastNotable.map({ Frames.seconds(range.lowerBound - $0) > Self.momentGap }) ?? true {
                        track.moments.append(range.lowerBound)
                    }
                    lastNotable = range.upperBound
                }
                for time in action.water ?? [] {
                    let index = Int((time / ClipAction.waterStep).rounded(.down))
                    guard let range = place(index, step: ClipAction.waterStep) else { continue }
                    if let last = track.water.last, last.upperBound == range.lowerBound {
                        track.water[track.water.count - 1] = last.lowerBound..<range.upperBound
                    } else {
                        track.water.append(range)
                    }
                }
            }
            timeline += segment.frameCount
        }
        var lastWater: Int?
        for stretch in track.water {
            if lastWater.map({ Frames.seconds(stretch.lowerBound - $0) > Self.waterGap }) ?? true {
                track.moments.append(stretch.lowerBound)
            }
            lastWater = stretch.upperBound
        }
        track.moments = track.moments.sorted().reduce(into: []) { kept, start in
            if kept.last.map({ Frames.seconds(start - $0) >= Self.momentSpacing }) ?? true { kept.append(start) }
        }
        return track
    }
}
