import Foundation

/// Something said in a clip. Times are seconds from the clip's start.
public struct SpokenLine: Codable, Hashable, Sendable {
    public let start: Double
    public let end: Double
    public let text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }

    /// Joins words into lines, starting a new one after a sentence or a pause.
    public static func lines(from words: [SpokenLine]) -> [SpokenLine] {
        var lines: [SpokenLine] = []
        var endsSentence = true
        for word in words {
            if let last = lines.last, !endsSentence, word.start - last.end < 1.5 {
                lines[lines.count - 1] = SpokenLine(start: last.start, end: word.end, text: last.text + word.text)
            } else {
                lines.append(word)
            }
            let text = word.text.trimmingCharacters(in: .whitespaces)
            // Spaces can arrive on their own, and don't change whether the sentence is over.
            if let mark = text.last { endsSentence = ".?!。？！".contains(mark) }
        }
        return lines.compactMap { line in
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : SpokenLine(start: line.start, end: line.end, text: text)
        }
    }
}

/// A line where it plays on the timeline.
public struct TranscriptEntry: Hashable, Identifiable, Sendable {
    public struct ID: Hashable, Sendable {
        /// Where it is in the footage, and which use of that footage this is. Splitting changes neither, so a list of
        /// lines stays put.
        let sourceFrame: Int
        let use: Int
    }

    public let id: ID
    public let timelineFrame: Int
    public let text: String
    /// Whether it's left out of the video.
    public let isHidden: Bool
    /// Whether its segment is muted.
    public let isMuted: Bool
    let segmentID: UUID
    /// The footage it's in, without any that belongs to another segment.
    let sourceRange: Range<Int>

    /// Whether it's being said at a timeline frame.
    public func contains(_ frame: Int) -> Bool {
        (timelineFrame..<timelineFrame + sourceRange.count).contains(frame)
    }
}

extension Moment {
    /// The clip to listen to. Every microphone hears the same drive, so one is enough.
    public var spokenClip: Clip? {
        clips.filter(\.value.hasAudio).min { $0.key < $1.key }?.value
    }
}

extension Project {
    /// Everything said, in timeline order. Footage used twice has its lines twice, and removed footage has none.
    public func transcript(from spoken: [ClipLocation: [SpokenLine]]) -> [TranscriptEntry] {
        var lines: [(start: Int, middle: Int, end: Int, text: String)] = []
        var momentStart = 0
        for moment in moments {
            if let clip = moment.spokenClip {
                for line in spoken[clip.location] ?? [] {
                    let start = momentStart + clip.delay + Frames.count(seconds: line.start)
                    let middle = momentStart + clip.delay + Frames.count(seconds: (line.start + line.end) / 2)
                    let last = momentStart + moment.frameCount
                    let end = momentStart + clip.delay + Int((line.end * Double(Frames.perSecond)).rounded(.up))
                    lines.append((start, min(middle, last - 1), min(max(end, middle + 1), last), line.text))
                }
            }
            momentStart += moment.frameCount
        }

        var entries: [TranscriptEntry] = []
        var uses: [Int: Int] = [:]
        var timeline = 0
        for segment in segments {
            let range = segment.sourceStart..<segment.sourceStart + segment.frameCount
            // A line across a split belongs to the side with most of it, so it's never listed twice.
            for line in lines where range.contains(line.middle) {
                let use = uses[line.start, default: 0]
                uses[line.start] = use + 1
                entries.append(TranscriptEntry(
                    id: .init(sourceFrame: line.start, use: use),
                    timelineFrame: timeline + max(0, line.start - segment.sourceStart),
                    text: line.text, isHidden: segment.settings.isHidden,
                    isMuted: segment.settings.audio == .muted, segmentID: segment.id,
                    sourceRange: max(line.start, range.lowerBound)..<min(line.end, range.upperBound)))
            }
            timeline += segment.frameCount
        }
        return entries
    }
}
