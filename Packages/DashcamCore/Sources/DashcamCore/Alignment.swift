import Foundation

// Cameras rarely start at the same instant, least of all when the dashcam turns on. Matching their clips takes two steps:
// `FootageLibrary.pair` goes by the times in the filenames, so a whole card can be listed without opening it. Then
// `Moment.aligned` uses the real lengths, once they're known, to work out how late each camera was.

extension FootageLibrary {
    /// How late a camera can be and still be matched, however short the clips are. The Miofive S1's second camera
    /// is stamped 3 or 4 seconds after its first at every power-on.
    static let minimumLateStart: TimeInterval = 10

    /// Joins moments where one camera started later than another.
    ///
    /// A clip can be nearly half a recording late. Past that, it's closer to the next one.
    static func joinLateStarts(_ moments: [FoundMoment], usualLength: TimeInterval) -> [FoundMoment] {
        let limit = max(minimumLateStart, usualLength / 2)
        var joined: [FoundMoment] = []
        for (index, moment) in moments.enumerated() {
            guard let last = joined.last, last.canInclude(moment) else { joined.append(moment); continue }
            let late = moment.start.timeIntervalSince(last.start)
            // With short clips, this can be the early half of the next pair instead.
            let rival = moments[(index + 1)...]
                .prefix { $0.start.timeIntervalSince(moment.start) < late }
                .first { !$0.clips.keys.allSatisfy { last.clips[$0] == nil } }
            if late < limit, !(rival?.canInclude(moment) ?? false) {
                joined[joined.count - 1].clips.merge(moment.clips) { first, _ in first }
            } else {
                joined.append(moment)
            }
        }
        return joined
    }
}

extension FoundMoment {
    /// Whether another moment has only other cameras, and nothing shows that it was at a different time.
    fileprivate func canInclude(_ other: FoundMoment) -> Bool {
        let isTogether = other.start.timeIntervalSince(start) <= FootageLibrary.pairingTolerance
        guard isTogether || isParking == other.isParking, other.clips.keys.allSatisfy({ clips[$0] == nil }) else { return false }
        let ends = clips.values.map { clip in clip.duration.map { clip.start.addingTimeInterval($0) } }
        // Only a few clips have been opened, so an end is usually unknown.
        return ends.contains { $0.map { $0 > other.start } ?? true }
    }
}

extension Moment {
    /// The most the filenames can be wrong about how late a camera was. Dashcams correct their clock when they find
    /// GPS, which is often between one camera starting and the other. The Miofive S1 is up to 2 seconds out.
    static let clockTolerance = Frames.count(seconds: 2)

    /// Lines up clips that were matched by name, now that their real lengths are known.
    ///
    /// Gives several moments if the clips turn out not to overlap, so a moment never has a stretch with no picture.
    /// - Parameter clips: Each camera's clip, with the start time from its filename.
    public static func aligned(utcOffset: Int, clips: [Camera: (start: Date, clip: Clip)]) -> [Moment] {
        var waiting = clips.filter { $0.value.clip.frameCount > 0 }
            .sorted { ($0.value.start, $0.key) < ($1.value.start, $1.key) }
        var moments: [Moment] = []
        while let start = waiting.first?.value.start {
            func lag(_ date: Date) -> TimeInterval { date.timeIntervalSince(start) }
            let onTime = waiting.prefix { lag($0.value.start) <= FootageLibrary.pairingTolerance }
            let length = onTime.map(\.value.clip.frameCount).max() ?? 0
            var placed = Dictionary(uniqueKeysWithValues: onTime.map { ($0.key, $0.value.clip) })
            var end = length
            waiting.removeFirst(onTime.count)
            while let (camera, late) = waiting.first {
                let clip = late.clip.starting(late: Frames.count(seconds: lag(late.start)), besideLength: length)
                guard clip.delay < end else { break }
                placed[camera] = clip
                end = max(end, clip.end)
                waiting.removeFirst()
            }
            moments.append(Moment(start: start, utcOffset: utcOffset, clips: placed))
        }
        return moments
    }
}

extension Clip {
    /// Places a clip that began after the others, which are `length` frames long.
    fileprivate func starting(late stamped: Int, besideLength length: Int) -> Clip {
        // Cameras usually move on to a new file together. Then a late one is shorter by exactly as much as it was late,
        // which is more accurate than the filenames and leaves no gap before the next clip.
        let missing = length - frameCount
        let endsTogether = missing >= Frames.perSecond && abs(missing - stamped) <= Moment.clockTolerance
        let delay = endsTogether ? missing : stamped
        // A camera that keeps running late records the start of the next moment too. Showing it here as well would
        // repeat it. Anything longer than that is footage only this camera has.
        let extra = delay + frameCount - length
        let isRepeat = extra > 0 && extra <= delay && delay < length
        return Clip(
            location: location, frameCount: isRepeat ? frameCount - extra : frameCount, hasAudio: hasAudio, delay: delay)
    }
}
