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

/// A clip found while browsing. Built from the filename alone, so listing a whole card is fast.
public struct FoundClip: Hashable, Sendable {
    public let location: ClipLocation
    public let camera: Camera
    public let start: Date
    public let utcOffset: Int
    public let fileSize: Int64

    public init(location: ClipLocation, camera: Camera, start: Date, utcOffset: Int, fileSize: Int64) {
        self.location = location
        self.camera = camera
        self.start = start
        self.utcOffset = utcOffset
        self.fileSize = fileSize
    }
}

/// What both cameras recorded from one starting moment.
public struct FoundMoment: Hashable, Identifiable, Sendable {
    public let start: Date
    public let utcOffset: Int
    public internal(set) var clips: [Camera: FoundClip]
    /// A guess based on when the next moment starts. The real length is read on import.
    public internal(set) var estimatedDuration: TimeInterval = 60

    public var id: Date { start }
}

/// An unbroken stretch of recording.
public struct FoundDrive: Hashable, Identifiable, Sendable {
    public let moments: [FoundMoment]
    public var id: Date { moments[0].start }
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
    /// The A and B files of a pair can be stamped slightly apart.
    static let pairingTolerance: TimeInterval = 1
    static let maximumClipLength: TimeInterval = 60
    /// Recording that resumes within this time counts as the same drive.
    static let driveGapTolerance: TimeInterval = 5

    /// Pairs up clips and groups them by day, newest day first and each day in recording order.
    public static func organize(_ clips: [FoundClip]) -> [FoundDay] {
        let moments = pair(clips)
        var drives: [[FoundMoment]] = []
        for moment in moments {
            if let last = drives.last?.last,
               moment.start.timeIntervalSince(last.start) <= maximumClipLength + driveGapTolerance {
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

    static func pair(_ clips: [FoundClip]) -> [FoundMoment] {
        var moments: [FoundMoment] = []
        let sorted = clips.sorted {
            ($0.start, $0.camera.rawValue, $0.location.path) < ($1.start, $1.camera.rawValue, $1.location.path)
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
                moments.append(FoundMoment(start: clip.start, utcOffset: clip.utcOffset, clips: [clip.camera: clip]))
            }
        }
        for index in moments.indices.dropLast() {
            let untilNext = moments[index + 1].start.timeIntervalSince(moments[index].start)
            moments[index].estimatedDuration = min(maximumClipLength, untilNext)
        }
        return moments
    }
}
