import AVFoundation
import DashcamCore

/// Turns a plan into something AVFoundation can play or export straight from the original files.
public struct Rendering: Sendable {
    /// The files and times used, without layout. While this is unchanged, a player can keep its item.
    public struct MediaLayout: Hashable, Sendable {
        struct Run: Hashable, Sendable {
            let momentIndex: Int
            let available: Set<Camera>
            let sourceOffset: Int
            let outputStart: Int
            var frameCount: Int
        }
        let runs: [Run]

        /// Joins slices that play on from one another, so splitting alone changes nothing.
        public init(plan: RenderPlan) {
            var runs: [Run] = []
            for slice in plan.slices {
                if let last = runs.last, last.momentIndex == slice.momentIndex, last.available == slice.available,
                   last.sourceOffset + last.frameCount == slice.sourceOffset {
                    runs[runs.count - 1].frameCount += slice.frameCount
                } else {
                    runs.append(Run(
                        momentIndex: slice.momentIndex, available: slice.available, sourceOffset: slice.sourceOffset,
                        outputStart: slice.outputStart, frameCount: slice.frameCount))
                }
            }
            self.runs = runs
        }
    }

    /// Safe to share because it's an immutable copy.
    public nonisolated(unsafe) let asset: AVComposition
    /// Largest picture among the clips. Export renders at this size.
    public let fullSize: CGSize
    /// Needed to enhance colours. Footage without any keeps its original ones.
    public var levels: ColorMeter.Levels = [:]
    private let clips: [Int: [Camera: ClipStore.LoadedClip]]
    private let audioTrackIDs: Set<CMPersistentTrackID>

    static func time(_ frames: Int) -> CMTime {
        CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(Frames.perSecond))
    }

    private static func videoTrackID(_ camera: Camera) -> CMPersistentTrackID { CMPersistentTrackID(1 + camera.order * 2) }
    private static func audioTrackID(_ camera: Camera) -> CMPersistentTrackID { CMPersistentTrackID(2 + camera.order * 2) }

    /// Lays out the media. Every camera is always included, so changing layout needs no rebuild.
    @concurrent
    public static func make(media: MediaLayout, project: Project, store: ClipStore) async throws -> Rendering {
        var clips: [Int: [Camera: ClipStore.LoadedClip]] = [:]
        for index in Set(media.runs.map(\.momentIndex)) {
            for (camera, clip) in project.moments[index].clips {
                try Task.checkCancellation()
                clips[index, default: [:]][camera] = try await store.clip(at: clip.location)
            }
        }

        let composition = AVMutableComposition()
        var audioTrackIDs: Set<CMPersistentTrackID> = []
        for camera in Set(clips.values.flatMap(\.keys)).sorted() {
            let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: videoTrackID(camera))
            let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: audioTrackID(camera))
            guard let video, let audio else { throw ClipStore.Failure.noVideo }
            var videoEnd = CMTime.zero
            var audioEnd = CMTime.zero
            for run in media.runs where run.available.contains(camera) {
                guard let clip = clips[run.momentIndex]?[camera] else { continue }
                let start = time(run.outputStart)
                let wanted = CMTimeRange(start: time(run.sourceOffset), duration: time(run.frameCount))
                let place = { (range: CMTimeRange) in start + (range.start - wanted.start) }

                let picture = wanted.intersection(clip.videoRange)
                try append(clip.video, range: picture, at: place(picture), to: video, end: &videoEnd)
                if let source = clip.audio, let audioRange = clip.audioRange {
                    // Sound often ends slightly before the picture. The rest stays silent.
                    let sound = wanted.intersection(audioRange)
                    if !sound.isEmpty { try append(source, range: sound, at: place(sound), to: audio, end: &audioEnd) }
                }
            }
            if videoEnd == .zero { composition.removeTrack(video) }
            if audioEnd == .zero { composition.removeTrack(audio) } else { audioTrackIDs.insert(audio.trackID) }
        }

        let sizes = clips.values.flatMap(\.values).map(\.displaySize)
        // Big enough to show the largest picture at full size, whatever its shape.
        let height = (sizes.map { max($0.height, $0.width * 9 / 16) }.max() ?? 1080) / 2
        guard let asset = composition.copy() as? AVComposition else { throw ClipStore.Failure.unavailable }
        return Rendering(
            asset: asset, fullSize: CGSize(width: (height * 16 / 9).rounded() * 2, height: height.rounded() * 2),
            clips: clips, audioTrackIDs: audioTrackIDs)
    }

    private static func append(
        _ source: AVAssetTrack, range: CMTimeRange, at start: CMTime,
        to track: AVMutableCompositionTrack, end: inout CMTime
    ) throws {
        if start > end { track.insertEmptyTimeRange(CMTimeRange(start: end, end: start)) }
        try track.insertTimeRange(range, of: source, at: start)
        end = start + range.duration
    }

    // MARK: Layout

    public func videoComposition(plan: RenderPlan, renderSize: CGSize) -> AVVideoComposition {
        // AVFoundation's own compositor can only lay pictures out, but it's the quickest at that.
        let needsEffects = plan.slices.contains {
            !$0.stampBlurs.isEmpty || !$0.crops.isEmpty || !$0.annotations.isEmpty
                || ($0.enhancement > 0 && !levels.isEmpty)
        }
        let instructions: [any AVVideoCompositionInstructionProtocol] =
            needsEffects ? effectInstructions(plan: plan, renderSize: renderSize) : layerInstructions(plan: plan, renderSize: renderSize)
        return AVVideoComposition(configuration: .init(
            colorPrimaries: AVVideoColorPrimaries_ITU_R_709_2,
            colorTransferFunction: AVVideoTransferFunction_ITU_R_709_2,
            colorYCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_709_2,
            customVideoCompositorClass: needsEffects ? EffectCompositor.self : nil,
            frameDuration: Self.time(1), instructions: instructions, renderSize: renderSize))
    }

    /// Where a camera's picture is when it fills the frame, as fractions. Smaller than the frame if it isn't 16:9.
    public func pictureFrame(of camera: Camera, momentIndex: Int) -> CGRect {
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard let clip = clips[momentIndex]?[camera] else { return whole }
        let wide = CGRect(x: 0, y: 0, width: 16, height: 9)
        let rect = Self.fit(clip, in: wide).rect
        return CGRect(x: rect.minX / 16, y: rect.minY / 9, width: rect.width / 16, height: rect.height / 9)
    }

    private func layerInstructions(plan: RenderPlan, renderSize: CGSize) -> [any AVVideoCompositionInstructionProtocol] {
        let frame = CGRect(origin: .zero, size: renderSize)
        return plan.slices.map { slice in
            let start = Self.time(slice.outputStart)
            var layers: [AVVideoCompositionLayerInstruction] = []
            if let mini = slice.mini, let camera = slice.miniCamera {
                layers += [layer(camera, in: slice, fitting: Self.rect(of: mini, in: frame), at: start)].compactMap(\.self)
            }
            layers += [layer(slice.fullscreen, in: slice, fitting: frame, at: start)].compactMap(\.self)
            // Only cameras listed here are decoded, so a hidden camera costs nothing.
            return AVVideoCompositionInstruction(configuration: .init(
                layerInstructions: layers,
                timeRange: CMTimeRange(start: start, duration: Self.time(slice.frameCount))))
        }
    }

    private func effectInstructions(plan: RenderPlan, renderSize: CGSize) -> [any AVVideoCompositionInstructionProtocol] {
        let frame = CGRect(origin: .zero, size: renderSize)
        // Segments that were split or duplicated often share their text.
        var labels: [Annotation: CGImage] = [:]
        // Everything from one camera on one drive shares a grade.
        var cubes: [ColorGrade: ColorCube] = [:]
        func cube(for camera: Camera, in slice: RenderPlan.Slice) -> ColorCube? {
            guard slice.enhancement > 0, let levels = levels[slice.momentIndex]?[camera] else { return nil }
            let grade = ColorGrade(levels: levels, strength: slice.enhancement)
            if cubes[grade] == nil { cubes[grade] = ColorCube(grade) }
            return cubes[grade]
        }
        return plan.slices.map { slice in
            // From back to front.
            var pictures: [(Camera, CGRect)] = [(slice.fullscreen, frame)]
            if let mini = slice.mini, let camera = slice.miniCamera { pictures.append((camera, Self.rect(of: mini, in: frame))) }
            return EffectInstruction(
                timeRange: CMTimeRange(start: Self.time(slice.outputStart), duration: Self.time(slice.frameCount)),
                pictures: pictures.compactMap { camera, rect in
                    guard let clip = clips[slice.momentIndex]?[camera] else { return nil }
                    let fitted = Self.fit(clip, in: rect, crop: slice.crops[camera])
                    return .init(
                        trackID: Self.videoTrackID(camera), transform: fitted.transform, frame: fitted.rect,
                        blur: slice.stampBlurs[camera].map { $0.rect(in: fitted.rect) },
                        colors: cube(for: camera, in: slice))
                },
                annotations: slice.annotations.compactMap { annotation in
                    let rect = annotation.region.rect(in: frame)
                    switch annotation.kind {
                    case .blur: return .blur(rect)
                    case .block: return .block(rect)
                    case .text(let text):
                        if labels[annotation] == nil { labels[annotation] = TextLabel.image(text, size: rect.size) }
                        return labels[annotation].map { .image($0, rect) }
                    }
                })
        }
    }

    private static func rect(of mini: MiniFrame, in frame: CGRect) -> CGRect {
        CGRect(
            x: mini.x * frame.width, y: mini.y * frame.height,
            width: mini.scale * frame.width, height: mini.scale * frame.height)
    }

    /// Centres a clip's picture, or the part of it to keep, in a rectangle, as large as fits.
    /// The transform places the whole picture, so whatever is outside the returned rectangle must be cut off.
    private static func fit(
        _ clip: ClipStore.LoadedClip, in rect: CGRect, crop: Region? = nil
    ) -> (transform: CGAffineTransform, rect: CGRect) {
        let whole = CGRect(origin: .zero, size: clip.naturalSize).applying(clip.transform)
        let picture = crop?.rect(in: whole) ?? whole
        let scale = min(rect.width / picture.width, rect.height / picture.height)
        let size = CGSize(width: picture.width * scale, height: picture.height * scale)
        let fitted = CGRect(origin: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), size: size)
        let transform = clip.transform
            .concatenating(.init(translationX: -picture.minX, y: -picture.minY))
            .concatenating(.init(scaleX: scale, y: scale))
            .concatenating(.init(translationX: fitted.minX, y: fitted.minY))
        return (transform, fitted)
    }

    private func layer(
        _ camera: Camera, in slice: RenderPlan.Slice, fitting rect: CGRect, at time: CMTime
    ) -> AVVideoCompositionLayerInstruction? {
        guard let clip = clips[slice.momentIndex]?[camera] else { return nil }
        var configuration = AVVideoCompositionLayerInstruction.Configuration(trackID: Self.videoTrackID(camera))
        configuration.setTransform(Self.fit(clip, in: rect).transform, at: time)
        return AVVideoCompositionLayerInstruction(configuration: configuration)
    }

    /// Every microphone is in the composition. This turns the right one up at each point.
    public func audioMix(plan: RenderPlan) -> AVAudioMix {
        let mix = AVMutableAudioMix()
        mix.inputParameters = Camera.allCases.filter { audioTrackIDs.contains(Self.audioTrackID($0)) }.map { camera in
            let parameters = AVMutableAudioMixInputParameters()
            parameters.trackID = Self.audioTrackID(camera)
            var volume: Float?
            for slice in plan.slices {
                let wanted: Float = slice.audio == camera ? 1 : 0
                if wanted != volume { parameters.setVolume(wanted, at: Self.time(slice.outputStart)) }
                volume = wanted
            }
            return parameters
        }
        return mix
    }
}
