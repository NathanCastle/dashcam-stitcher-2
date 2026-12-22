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
        let instructions = plan.slices.map { slice in
            let start = Self.time(slice.outputStart)
            let frame = CGRect(origin: .zero, size: renderSize)
            var layers: [AVVideoCompositionLayerInstruction] = []
            if let mini = slice.mini, let camera = slice.miniCamera {
                let rect = CGRect(
                    x: mini.x * frame.width, y: mini.y * frame.height,
                    width: mini.scale * frame.width, height: mini.scale * frame.height)
                layers += [layer(camera, in: slice, fitting: rect, at: start)].compactMap(\.self)
            }
            layers += [layer(slice.fullscreen, in: slice, fitting: frame, at: start)].compactMap(\.self)
            // Only cameras listed here are decoded, so a hidden camera costs nothing.
            return AVVideoCompositionInstruction(configuration: .init(
                layerInstructions: layers,
                timeRange: CMTimeRange(start: start, duration: Self.time(slice.frameCount))))
        }
        return AVVideoComposition(configuration: .init(
            colorPrimaries: AVVideoColorPrimaries_ITU_R_709_2,
            colorTransferFunction: AVVideoTransferFunction_ITU_R_709_2,
            colorYCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_709_2,
            frameDuration: Self.time(1), instructions: instructions, renderSize: renderSize))
    }

    private func layer(
        _ camera: Camera, in slice: RenderPlan.Slice, fitting rect: CGRect, at time: CMTime
    ) -> AVVideoCompositionLayerInstruction? {
        guard let clip = clips[slice.momentIndex]?[camera] else { return nil }
        let picture = CGRect(origin: .zero, size: clip.naturalSize).applying(clip.transform)
        let scale = min(rect.width / picture.width, rect.height / picture.height)
        let transform = clip.transform
            .concatenating(.init(translationX: -picture.minX, y: -picture.minY))
            .concatenating(.init(scaleX: scale, y: scale))
            .concatenating(.init(
                translationX: rect.midX - picture.width * scale / 2, y: rect.midY - picture.height * scale / 2))
        var configuration = AVVideoCompositionLayerInstruction.Configuration(trackID: Self.videoTrackID(camera))
        configuration.setTransform(transform, at: time)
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
