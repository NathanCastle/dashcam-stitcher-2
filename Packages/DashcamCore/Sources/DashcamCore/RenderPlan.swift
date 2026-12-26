import Foundation

/// The finished video as a list of slices. Preview and export both use it, so they always agree.
public struct RenderPlan: Hashable, Sendable {
    /// A stretch where the source files and the layout stay the same.
    public struct Slice: Hashable, Sendable {
        public let segmentID: UUID
        public let momentIndex: Int
        /// First frame, counted from the moment's start. Each clip's `delay` says where it is in the clip.
        public let sourceOffset: Int
        public let outputStart: Int
        public let frameCount: Int
        /// Cameras with footage throughout the slice.
        public let available: Set<Camera>
        public let fullscreen: Camera
        /// Set together with `miniCamera`.
        public let mini: MiniFrame?
        public let miniCamera: Camera?
        public let audio: Camera?
        /// The part of each camera's picture to blur. Only has cameras that are showing.
        public let stampBlurs: [Camera: Region]
        /// The part of each camera's picture to keep, when the stamp is cropped out. Only has cameras that are showing.
        public let crops: [Camera: Region]
        /// How much to enhance the colours. 0 leaves them alone.
        public let enhancement: Double
        /// Whether to compare frames to clean up noise.
        public let reducesNoise: Bool
        /// How much to straighten each camera's picture. Only has cameras that are showing and need it.
        public let lenses: [Camera: Lens]
        public let annotations: [Annotation]

        public var outputEnd: Int { outputStart + frameCount }
    }

    public let slices: [Slice]
    /// Every camera in the project, in display order.
    public let cameras: [Camera]
    /// Each segment's place on the timeline and in the output. Hidden segments have no output place.
    private let spans: [(timelineStart: Int, frameCount: Int, outputStart: Int?)]

    public var frameCount: Int { slices.last?.outputEnd ?? 0 }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.slices == rhs.slices }
    public func hash(into hasher: inout Hasher) { hasher.combine(slices) }

    public init(project: Project) {
        let projectCameras = project.cameras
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
                // Cut wherever a camera's clip starts or ends, so a slice has the same cameras throughout.
                let cameras = moment.cameras(at: place.offset)
                guard let nextCut = moment.clips.values.flatMap({ [$0.delay, $0.end] }).filter({ $0 > place.offset }).min()
                else { break }
                let count = min(nextCut - place.offset, segment.frameCount - consumed)
                let settings = segment.settings
                guard let picture = settings.picture(available: cameras, cameras: projectCameras) else { break }
                var stampBlurs: [Camera: Region] = [:]
                var crops: [Camera: Region] = [:]
                var lenses: [Camera: Lens] = [:]
                for camera in [picture.fullscreen, picture.mini].compactMap(\.self) {
                    if project.straightening.isOn {
                        lenses[camera] = project.lens(of: camera, in: moment)?.scaled(by: project.straightening.strength)
                    }
                    let stamp = project.stampRegion(for: camera, in: moment)
                    switch project.stampRemoval.method {
                    case .off: break
                    case .blur: stampBlurs[camera] = stamp
                    case .crop: crops[camera] = stamp?.largestCropAvoiding
                    }
                }
                slices.append(Slice(
                    segmentID: segment.id,
                    momentIndex: place.index,
                    sourceOffset: place.offset,
                    outputStart: output,
                    frameCount: count,
                    available: cameras,
                    fullscreen: picture.fullscreen,
                    mini: picture.mini == nil ? nil : settings.mini,
                    miniCamera: picture.mini,
                    audio: Self.audio(for: settings.audio, in: moment, available: cameras),
                    stampBlurs: stampBlurs,
                    crops: crops,
                    enhancement: project.enhancement.isOn ? project.enhancement.strength : 0,
                    reducesNoise: project.noiseReduction.isOn,
                    lenses: lenses,
                    annotations: settings.annotations))
                consumed += count
                output += count
            }
        }
        cameras = projectCameras
        self.slices = slices
        self.spans = spans
    }

    /// Every microphone hears the same drive, so another one stands in when the chosen one is missing.
    private static func audio(for choice: AudioChoice, in moment: Moment, available: Set<Camera>) -> Camera? {
        guard let preferred = choice.camera else { return nil }
        let recorded = available.filter { moment.clips[$0]?.hasAudio == true }
        return recorded.contains(preferred) ? preferred : recorded.min()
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
