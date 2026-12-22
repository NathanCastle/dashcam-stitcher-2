import Foundation

/// The finished video as a list of slices. Preview and export both use it, so they always agree.
public struct RenderPlan: Hashable, Sendable {
    /// A stretch where the source files and the layout stay the same.
    public struct Slice: Hashable, Sendable {
        public let segmentID: UUID
        public let momentIndex: Int
        /// First frame within the moment's clips.
        public let sourceOffset: Int
        public let outputStart: Int
        public let frameCount: Int
        /// Cameras with footage throughout the slice.
        public let available: Set<Camera>
        public let fullscreen: Camera
        public let mini: MiniFrame?
        public let audio: Camera?

        public var outputEnd: Int { outputStart + frameCount }
    }

    public let slices: [Slice]
    /// Each segment's place on the timeline and in the output. Hidden segments have no output place.
    private let spans: [(timelineStart: Int, frameCount: Int, outputStart: Int?)]

    public var frameCount: Int { slices.last?.outputEnd ?? 0 }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.slices == rhs.slices }
    public func hash(into hasher: inout Hasher) { hasher.combine(slices) }

    public init(project: Project) {
        var slices: [Slice] = []
        var spans: [(timelineStart: Int, frameCount: Int, outputStart: Int?)] = []
        var timeline = 0
        var output = 0
        for segment in project.segments {
            let hidden = segment.settings.isHidden
            spans.append((timeline, segment.frameCount, hidden ? nil : output))
            timeline += segment.frameCount
            if hidden { continue }

            var consumed = 0
            while consumed < segment.frameCount,
                  let place = project.moment(atSourceFrame: segment.sourceStart + consumed) {
                let moment = project.moments[place.index]
                // Cut wherever a camera's clip ends, so a slice never runs past its footage.
                let available = moment.clips.filter { $0.value.frameCount > place.offset }
                guard let nextEnd = available.values.map(\.frameCount).min() else { break }
                let count = min(nextEnd - place.offset, segment.frameCount - consumed)
                let settings = segment.settings
                let cameras = Set(available.keys)
                let fullscreen = cameras.contains(settings.fullscreen)
                    ? settings.fullscreen : settings.fullscreen.opposite
                let showsMini = settings.showsMini && cameras.count == 2
                slices.append(Slice(
                    segmentID: segment.id,
                    momentIndex: place.index,
                    sourceOffset: place.offset,
                    outputStart: output,
                    frameCount: count,
                    available: cameras,
                    fullscreen: fullscreen,
                    mini: showsMini ? settings.mini : nil,
                    audio: Self.audio(for: settings.audio, in: moment)))
                consumed += count
                output += count
            }
        }
        self.slices = slices
        self.spans = spans
    }

    /// Both microphones hear the same drive, so the other one stands in when the chosen one is missing.
    private static func audio(for choice: AudioChoice, in moment: Moment) -> Camera? {
        guard let preferred = choice.camera else { return nil }
        return [preferred, preferred.opposite].first { moment.clips[$0]?.hasAudio == true }
    }

    /// Converts a timeline frame to the output. Inside a hidden segment, gives where the video resumes.
    public func outputFrame(timelineFrame: Int) -> Int {
        for span in spans where timelineFrame < span.timelineStart + span.frameCount {
            if let output = span.outputStart { return output + max(0, timelineFrame - span.timelineStart) }
        }
        return frameCount
    }

    public func timelineFrame(outputFrame: Int) -> Int {
        var end = 0
        for span in spans {
            guard let output = span.outputStart else { continue }
            if outputFrame < output + span.frameCount { return span.timelineStart + max(0, outputFrame - output) }
            end = span.timelineStart + span.frameCount
        }
        return end
    }
}
