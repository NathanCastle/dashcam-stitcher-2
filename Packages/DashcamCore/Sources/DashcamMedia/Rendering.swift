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
    /// How late each clip starts in its moment, in frames.
    private let delays: [Int: [Camera: Int]]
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
                guard let clip = clips[run.momentIndex]?[camera],
                      let delay = project.moments[run.momentIndex].clips[camera]?.delay else { continue }
                let start = time(run.outputStart)
                let wanted = CMTimeRange(start: time(run.sourceOffset - delay), duration: time(run.frameCount))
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
            clips: clips, delays: clips.keys.reduce(into: [:]) { $0[$1] = project.moments[$1].clips.mapValues(\.delay) },
            audioTrackIDs: audioTrackIDs)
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
            !$0.stampBlurs.isEmpty || !$0.crops.isEmpty || !$0.lenses.isEmpty || !$0.annotations.isEmpty
                || ($0.reducesNoise && NoiseReducer.isAvailable)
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

    /// Where a stamp's region shows in the frame, as fractions. Straightened regions have curved edges, so this is the
    /// rectangle around one.
    public func stampFrame(_ region: Region, in slice: RenderPlan.Slice) -> CGRect {
        let camera = slice.fullscreen
        let wide = CGRect(x: 0, y: 0, width: 16, height: 9)
        guard let clip = clips[slice.momentIndex]?[camera] else { return region.rect(in: CGRect(x: 0, y: 0, width: 1, height: 1)) }
        let fitted = Self.fit(clip, in: wide, crop: slice.crops[camera], lens: slice.lenses[camera])
        var rect = region.rect(in: fitted.warp?.picture ?? fitted.rect)
        if let warp = fitted.warp, let lens = slice.lenses[camera] {
            let half = warp.picture.width / 2
            let points = stride(from: 0.0, through: 1, by: 0.05).flatMap { step in
                let (x, y) = (rect.minX + step * rect.width, rect.minY + step * rect.height)
                return [
                    CGPoint(x: x, y: rect.minY), CGPoint(x: x, y: rect.maxY),
                    CGPoint(x: rect.minX, y: y), CGPoint(x: rect.maxX, y: y),
                ]
            }.map { lens.straightened(CGPoint(x: ($0.x - warp.middle.x) / half, y: ($0.y - warp.middle.y) / half)) }
            let (x, y) = (points.map(\.x), points.map(\.y))
            rect = CGRect(
                x: warp.middle.x + (x.min() ?? 0) * half, y: warp.middle.y + (y.min() ?? 0) * half,
                width: ((x.max() ?? 0) - (x.min() ?? 0)) * half, height: ((y.max() ?? 0) - (y.min() ?? 0)) * half)
        }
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
        func grade(for camera: Camera, in slice: RenderPlan.Slice) -> ColorGrade? {
            guard slice.enhancement > 0, let levels = levels[slice.momentIndex]?[camera] else { return nil }
            return ColorGrade(levels: levels, strength: slice.enhancement)
        }
        let reducesNoise = NoiseReducer.isAvailable
        return plan.slices.map { slice in
            // From back to front.
            var pictures: [(Camera, CGRect)] = [(slice.fullscreen, frame)]
            if let mini = slice.mini, let camera = slice.miniCamera { pictures.append((camera, Self.rect(of: mini, in: frame))) }
            return EffectInstruction(
                timeRange: CMTimeRange(start: Self.time(slice.outputStart), duration: Self.time(slice.frameCount)),
                pictures: pictures.compactMap { camera, rect in
                    guard let clip = clips[slice.momentIndex]?[camera] else { return nil }
                    let fitted = Self.fit(clip, in: rect, crop: slice.crops[camera], lens: slice.lenses[camera])
                    return .init(
                        trackID: Self.videoTrackID(camera), transform: fitted.transform, frame: fitted.rect,
                        lens: fitted.warp,
                        blur: slice.stampBlurs[camera].map { $0.rect(in: fitted.warp?.picture ?? fitted.rect) },
                        colors: grade(for: camera, in: slice),
                        noise: slice.reducesNoise && reducesNoise ? .init(
                            clip: clip,
                            shift: Self.time(slice.sourceOffset - (delays[slice.momentIndex]?[camera] ?? 0) - slice.outputStart)) : nil)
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
        _ clip: ClipStore.LoadedClip, in rect: CGRect, crop: Region? = nil, lens: Lens? = nil
    ) -> (transform: CGAffineTransform, rect: CGRect, warp: LensWarp?) {
        let whole = CGRect(origin: .zero, size: clip.naturalSize).applying(clip.transform)
        var picture = crop?.rect(in: whole) ?? whole
        let half = whole.width / 2
        let window = lens?.largestWindow(in: CGRect(
            x: (picture.minX - whole.midX) / half, y: (picture.minY - whole.midY) / half,
            width: picture.width / half, height: picture.height / half))
        // Straightening keeps the size at the middle, so the rest is the same as showing this part of the picture.
        if let window {
            picture = CGRect(
                x: whole.midX + window.minX * half, y: whole.midY + window.minY * half,
                width: window.width * half, height: window.height * half)
        }
        let scale = min(rect.width / picture.width, rect.height / picture.height)
        let size = CGSize(width: picture.width * scale, height: picture.height * scale)
        let fitted = CGRect(origin: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), size: size)
        let transform = clip.transform
            .concatenating(.init(translationX: -picture.minX, y: -picture.minY))
            .concatenating(.init(scaleX: scale, y: scale))
            .concatenating(.init(translationX: fitted.minX, y: fitted.minY))
        guard let lens, window != nil else { return (transform, fitted, nil) }
        let placed = CGRect(origin: .zero, size: clip.naturalSize).applying(transform)
        let warp = LensWarp(
            middle: CGPoint(x: placed.midX, y: placed.midY), bend: lens.halfAngle / (placed.width / 2), picture: placed)
        return (transform, fitted, warp)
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
