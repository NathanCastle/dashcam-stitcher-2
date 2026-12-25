import AVFoundation
import DashcamCore

/// Opens clips in place and keeps their loaded tracks, so later edits don't read the card again.
public actor ClipStore {
    public struct LoadedClip: Sendable {
        public let asset: AVURLAsset
        // Safe to share: these tracks are only read, and everything needed is loaded up front.
        nonisolated(unsafe) let video: AVAssetTrack
        nonisolated(unsafe) let audio: AVAssetTrack?
        let videoRange: CMTimeRange
        let audioRange: CMTimeRange?
        /// Size and orientation of the picture as displayed.
        let naturalSize: CGSize
        let transform: CGAffineTransform

        var displaySize: CGSize {
            let rect = CGRect(origin: .zero, size: naturalSize).applying(transform)
            return CGSize(width: abs(rect.width), height: abs(rect.height))
        }
    }

    public enum Failure: Error { case unavailable, noVideo }

    private var roots: [UUID: URL] = [:]
    private var loaded: [ClipLocation: LoadedClip] = [:]

    public init() {}

    public func setRoot(_ id: UUID, url: URL?) {
        guard roots[id] != url else { return }
        roots[id] = url
        loaded = loaded.filter { $0.key.rootID != id }
    }

    public func clip(at location: ClipLocation) async throws -> LoadedClip {
        if let clip = loaded[location] { return clip }
        guard let root = roots[location.rootID] else { throw Failure.unavailable }
        let url = location.path.isEmpty ? root : root.appending(path: location.path)
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noVideo }
        let (range, size, transform) = try await video.load(.timeRange, .naturalSize, .preferredTransform)
        let audio = try await asset.loadTracks(withMediaType: .audio).first
        let clip = LoadedClip(
            asset: asset, video: video, audio: audio, videoRange: range,
            audioRange: try await audio?.load(.timeRange), naturalSize: size, transform: transform)
        loaded[location] = clip
        return clip
    }

    /// Reads each clip's real length and lines up the cameras. Clips that can't be read are left out and counted.
    public func inspect(
        _ found: [FoundMoment], progress: @Sendable (Double) -> Void
    ) async throws -> (moments: [Moment], unreadable: Int) {
        let jobs = found.enumerated().flatMap { index, moment in moment.clips.values.map { (index, $0) } }
        var clips: [Int: [Camera: Clip]] = [:]
        var unreadable = 0
        var finished = 0
        try await withThrowingTaskGroup(of: (Int, Camera, Clip?).self) { group in
            var waiting = jobs.makeIterator()
            func startNext() {
                guard let (index, found) = waiting.next() else { return }
                group.addTask {
                    try Task.checkCancellation()
                    guard let loaded = try? await self.clip(at: found.location) else { return (index, found.camera, nil) }
                    let frames = Frames.count(seconds: loaded.videoRange.duration.seconds)
                    let clip = Clip(location: found.location, frameCount: frames, hasAudio: loaded.audio != nil)
                    return (index, found.camera, frames > 0 ? clip : nil)
                }
            }
            for _ in 0..<4 { startNext() }
            while let (index, camera, clip) = try await group.next() {
                if let clip { clips[index, default: [:]][camera] = clip } else { unreadable += 1 }
                finished += 1
                progress(Double(finished) / Double(jobs.count))
                startNext()
            }
        }
        let moments = found.enumerated().flatMap { index, moment in
            let stamped = (clips[index] ?? [:]).map { camera, clip in
                (camera, (start: moment.clips[camera]?.start ?? moment.start, clip: clip))
            }
            return Moment.aligned(utcOffset: moment.utcOffset, clips: Dictionary(uniqueKeysWithValues: stamped))
        }
        return (moments, unreadable)
    }
}
