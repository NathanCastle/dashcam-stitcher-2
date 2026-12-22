import Foundation

/// A place the user gave us access to: usually a memory card, sometimes a folder or a single file.
public struct FootageRoot: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let bookmark: Data

    public init(id: UUID = UUID(), name: String, bookmark: Data) {
        self.id = id
        self.name = name
        self.bookmark = bookmark
    }
}

/// Where a clip lives. Footage is always referenced in place, never copied.
public struct ClipLocation: Codable, Hashable, Sendable {
    public let rootID: UUID
    /// Path below the root. Empty when the root is the clip itself.
    public let path: String

    public init(rootID: UUID, path: String) {
        self.rootID = rootID
        self.path = path
    }
}

/// A clip found while browsing. Usually built from the filename alone, so listing a whole card is fast.
public struct FoundClip: Hashable, Sendable {
    public let location: ClipLocation
    public let camera: Camera
    public let start: Date
    public let utcOffset: Int
    public let fileSize: Int64
    public let isParking: Bool
    /// Known only for clips that had to be opened.
    public var duration: TimeInterval?

    public init(
        location: ClipLocation, camera: Camera, start: Date, utcOffset: Int, fileSize: Int64,
        isParking: Bool = false, duration: TimeInterval? = nil
    ) {
        self.location = location
        self.camera = camera
        self.start = start
        self.utcOffset = utcOffset
        self.fileSize = fileSize
        self.isParking = isParking
        self.duration = duration
    }
}

/// What every camera recorded from one starting moment.
public struct FoundMoment: Hashable, Identifiable, Sendable {
    public let start: Date
    public let utcOffset: Int
    public internal(set) var clips: [Camera: FoundClip]
    /// Usually a guess. The real length is read on import.
    public internal(set) var estimatedDuration: TimeInterval

    public var id: Date { start }
    public var isParking: Bool { clips.values.contains(where: \.isParking) }
}

/// An unbroken stretch of recording, either all driving or all parked.
public struct FoundDrive: Hashable, Identifiable, Sendable {
    public let moments: [FoundMoment]
    public var id: Date { moments[0].start }
    public var isParking: Bool { moments[0].isParking }
    public var estimatedDuration: TimeInterval { moments.reduce(0) { $0 + $1.estimatedDuration } }
}

/// All the drives that began on one calendar day, by the camera's own clock.
public struct FoundDay: Hashable, Identifiable, Sendable {
    /// Midnight UTC on the local calendar date. Format it with a GMT time zone.
    public let date: Date
    public let drives: [FoundDrive]
    public var id: Date { date }
    public var moments: [FoundMoment] { drives.flatMap(\.moments) }
}

public enum FootageLibrary {
    /// Clips from different cameras can be stamped slightly apart. More than this could join a short clip to the next.
    static let pairingTolerance: TimeInterval = 1
    /// Recording that resumes within this time counts as the same drive.
    static let driveGapTolerance: TimeInterval = 5

    /// Matches up the cameras' clips and groups them by day, newest day first and each day in recording order.
    public static func organize(_ clips: [FoundClip]) -> [FoundDay] {
        let moments = pair(clips)
        var drives: [[FoundMoment]] = []
        for moment in moments {
            if let last = drives.last?.last, last.isParking == moment.isParking,
               moment.start.timeIntervalSince(last.start) <= last.estimatedDuration + driveGapTolerance {
                drives[drives.count - 1].append(moment)
            } else {
                drives.append([moment])
            }
        }
        // A drive belongs to the day it began, so one that crosses midnight stays whole.
        let byDay = Dictionary(grouping: drives.map(FoundDrive.init)) { drive in
            let first = drive.moments[0]
            return Calendar.utc.startOfDay(for: first.start.addingTimeInterval(TimeInterval(first.utcOffset)))
        }
        return byDay
            .map { FoundDay(date: $0.key, drives: $0.value.sorted { $0.id < $1.id }) }
            .sorted { $0.date > $1.date }
    }

    /// Dashcams cut recordings to a fixed length, which the user can usually change. The clips that were opened
    /// show what it is. The median ignores an odd one out, such as a long video saved to the card.
    static func usualLength(of clips: [FoundClip]) -> TimeInterval {
        let known = clips.compactMap(\.duration).sorted()
        return known.isEmpty ? 60 : known[known.count / 2]
    }

    static func pair(_ clips: [FoundClip]) -> [FoundMoment] {
        let usualLength = usualLength(of: clips)
        var moments: [FoundMoment] = []
        let sorted = clips.sorted {
            ($0.start, $0.camera, $0.location.path) < ($1.start, $1.camera, $1.location.path)
        }
        for clip in sorted {
            if let index = moments.lastIndex(where: { moment in
                let sameStart = moment.start == clip.start
                let near = clip.start.timeIntervalSince(moment.start) <= pairingTolerance
                return sameStart || (near && moment.clips[clip.camera] == nil)
            }) {
                // The same recording can appear twice, such as in a "locked" folder. Keep the larger file.
                let existing = moments[index].clips[clip.camera]
                if existing.map({ $0.fileSize < clip.fileSize }) ?? true {
                    moments[index].clips[clip.camera] = clip
                }
            } else {
                moments.append(FoundMoment(
                    start: clip.start, utcOffset: clip.utcOffset, clips: [clip.camera: clip],
                    estimatedDuration: usualLength))
            }
        }
        for index in moments.indices {
            if let known = moments[index].clips.values.compactMap(\.duration).max() {
                moments[index].estimatedDuration = known
            } else if index + 1 < moments.endIndex {
                let untilNext = moments[index + 1].start.timeIntervalSince(moments[index].start)
                moments[index].estimatedDuration = min(usualLength, untilNext)
            }
        }
        return moments
    }
}
