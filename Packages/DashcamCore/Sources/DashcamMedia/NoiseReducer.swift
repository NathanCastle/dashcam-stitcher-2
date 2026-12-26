import AVFoundation
import DashcamCore
import Synchronization
import VideoToolbox
import os

/// A decoded picture and when it is in its clip.
struct VideoFrame: Sendable {
    // Safe to share: nothing changes a picture once it's in here.
    nonisolated(unsafe) let buffer: CVPixelBuffer
    let time: CMTime
}

/// The clip a picture comes from.
struct FrameSource: Sendable {
    let clip: ClipStore.LoadedClip
    /// Add this to a time in the finished video to get the time in the clip.
    let shift: CMTime
}

/// Cleans one camera's frames by comparing each with those around it.
protocol NoiseFilter: Sendable {
    /// The most frames it can use before and after the one being cleaned.
    var previousCount: Int { get }
    var nextCount: Int { get }
    /// Copies a picture into a form the filter can read and keep.
    func copy(_ buffer: CVPixelBuffer) throws -> CVPixelBuffer
    /// - Parameter isNew: Whether this doesn't follow on from the last frame. Needs at least one other frame.
    func clean(_ frame: VideoFrame, previous: [VideoFrame], next: [VideoFrame], isNew: Bool) async throws -> CVPixelBuffer
}

/// Runs a noise filter over frames as they're drawn. Call it for one frame at a time.
///
/// Drawing only provides the current frame, so this remembers the ones before it. After a jump there are none to
/// remember, so it reads the frames around the new place from the clip. Without that, a paused picture would never look
/// any different.
public actor NoiseReducer {
    /// Whether this device can reduce noise.
    public static var isAvailable: Bool {
        if makeFilter.withLock({ $0 != nil }) { return true }
        #if targetEnvironment(simulator)
        return false
        #else
        return VTTemporalNoiseFilterConfiguration.isSupported
        #endif
    }

    /// Replaces the system's filter in tests, because most Macs that run them don't have it.
    static let makeFilter = Mutex<(@Sendable () -> any NoiseFilter)?>(nil)

    private static let log = Logger(subsystem: "com.nathancastle.DashcamStitcher", category: "Super Enhance")
    /// Frames further apart than this don't follow on from each other.
    private static let longestStep = 0.1

    private struct Track {
        let filter: any NoiseFilter
        let size: CGSize
        var url: URL
        /// Oldest first.
        var history: [VideoFrame] = []
        /// The last frame as it was decoded. The same one arrives again for 24 fps footage, or when only a control changed.
        var last: VideoFrame?
        var cleaned: VideoFrame?
    }

    private var tracks: [CMPersistentTrackID: Track] = [:]
    /// Failing once usually means failing every time, so it's only logged once.
    private var hasFailed = false

    /// Gives nil when the frame has to stay as it is.
    func clean(_ frame: VideoFrame, of source: FrameSource, track id: CMPersistentTrackID) async -> VideoFrame? {
        do {
            let size = CGSize(width: CVPixelBufferGetWidth(frame.buffer), height: CVPixelBufferGetHeight(frame.buffer))
            let url = source.clip.asset.url
            var track: Track
            if let known = tracks[id], known.size == size {
                track = known
            } else {
                track = Track(filter: try Self.filter(for: size), size: size, url: url)
            }
            let step = track.last.map { (frame.time - $0.time).seconds } ?? .infinity
            if track.url == url, let last = track.last, step == 0 || last.buffer === frame.buffer {
                track.last = frame
                tracks[id] = track
                return track.cleaned
            }

            let isNew = track.url != url || step <= 0 || step > Self.longestStep
            var next: [VideoFrame] = []
            if isNew {
                (track.history, next) = try await Self.neighbours(of: frame.time, in: source.clip, for: track.filter)
            }
            let copy = VideoFrame(buffer: try track.filter.copy(frame.buffer), time: frame.time)
            let previous = Array(track.history.suffix(track.filter.previousCount))
            track.cleaned = previous.isEmpty && next.isEmpty ? nil : VideoFrame(
                buffer: try await track.filter.clean(copy, previous: previous, next: next, isNew: isNew), time: frame.time)
            track.url = url
            track.last = frame
            track.history = (previous + [copy]).suffix(max(track.filter.previousCount, 1))
            tracks[id] = track
            return track.cleaned
        } catch {
            tracks[id] = nil
            if !hasFailed { Self.log.error("Noise can't be reduced: \(error)") }
            hasFailed = true
            return nil
        }
    }

    private static func filter(for size: CGSize) throws -> any NoiseFilter {
        if let make = makeFilter.withLock(\.self) { return make() }
        #if targetEnvironment(simulator)
        throw ClipStore.Failure.unavailable
        #else
        return try TemporalNoiseFilter(size: size)
        #endif
    }

    private static func neighbours(
        of time: CMTime, in clip: ClipStore.LoadedClip, for filter: any NoiseFilter
    ) async throws -> (previous: [VideoFrame], next: [VideoFrame]) {
        // Enough for footage as slow as 20 fps.
        func length(_ frames: Int) -> CMTime { CMTime(value: CMTimeValue(frames + 1), timescale: 20) }
        let start = time - length(filter.previousCount)
        let range = CMTimeRange(start: start, end: time + length(filter.nextCount)).intersection(clip.videoRange)
        guard !range.isEmpty else { return ([], []) }
        let reader = try AVAssetReader(asset: clip.asset)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: clip.video, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        nonisolated(unsafe) let source = reader.outputProvider(for: output)
        try reader.start()
        defer { reader.cancelReading() }
        var frames: [VideoFrame] = []
        while let sample = try await source.next() {
            let picture = try sample.withUnsafeSampleBuffer { try $0.imageBuffer.map(filter.copy) }
            if let picture { frames.append(VideoFrame(buffer: picture, time: sample.presentationTimeStamp)) }
        }
        // The frame being cleaned is the last to start by then.
        let current = frames.lastIndex { $0.time.seconds <= time.seconds + 0.001 } ?? -1
        return (
            Array(frames.prefix(max(current, 0)).suffix(filter.previousCount)),
            Array(frames.dropFirst(current + 1).prefix(filter.nextCount)))
    }
}

#if !targetEnvironment(simulator)
/// Apple's temporal noise filter.
///
/// Only some devices have it, and it wasn't on the Mac this was written on.
private final class TemporalNoiseFilter: NoiseFilter {
    enum Failure: Error { case unsupported(CGSize), noBuffer(CVReturn), badParameters, copy(OSStatus) }

    /// From 0 to 1. Trail footage is mostly fine texture, which strong filtering would smear.
    private static let strength: Float = 0.5

    let previousCount: Int
    let nextCount: Int
    // Safe to share: `NoiseReducer` only uses a filter for one frame at a time.
    private nonisolated(unsafe) let processor = VTFrameProcessor()
    private nonisolated(unsafe) let transfer: VTPixelTransferSession
    private nonisolated(unsafe) let sources: CVPixelBufferPool
    private nonisolated(unsafe) let results: CVPixelBufferPool

    init(size: CGSize) throws {
        typealias Configuration = VTTemporalNoiseFilterConfiguration
        var (width, height) = (Int(size.width), Int(size.height))
        if let most = Configuration.maximumDimensions as CMVideoDimensions?, most.width > 0, most.height > 0 {
            // Larger pictures are cleaned at a smaller size, and enlarged again when they're drawn.
            let scale = min(1, Double(most.width) / size.width, Double(most.height) / size.height)
            if scale < 1 { (width, height) = (Int(size.width * scale) / 2 * 2, Int(size.height * scale) / 2 * 2) }
        }
        let usual = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let formats = Configuration.supportedSourcePixelFormats
        guard let format = formats.contains(usual) ? usual : formats.first,
              let configuration = Configuration(frameWidth: width, frameHeight: height, sourcePixelFormat: format)
        else { throw Failure.unsupported(size) }
        previousCount = configuration.previousFrameCount ?? 1
        nextCount = configuration.nextFrameCount ?? 0

        func pool(_ attributes: [String: Any]) throws -> CVPixelBufferPool {
            var attributes = attributes
            attributes[kCVPixelBufferPixelFormatTypeKey as String] = format
            attributes[kCVPixelBufferWidthKey as String] = width
            attributes[kCVPixelBufferHeightKey as String] = height
            attributes[kCVPixelBufferMetalCompatibilityKey as String] = true
            if attributes[kCVPixelBufferIOSurfacePropertiesKey as String] == nil {
                attributes[kCVPixelBufferIOSurfacePropertiesKey as String] = [String: Any]()
            }
            var pool: CVPixelBufferPool?
            let status = CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
            guard let pool else { throw Failure.noBuffer(status) }
            return pool
        }
        sources = try pool(configuration.sourcePixelBufferAttributes)
        results = try pool(configuration.destinationPixelBufferAttributes)
        var transfer: VTPixelTransferSession?
        let status = VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transfer)
        guard let transfer else { throw Failure.copy(status) }
        self.transfer = transfer
        try processor.startSession(configuration: configuration)
    }

    deinit { processor.endSession() }

    private static func buffer(from pool: CVPixelBufferPool) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        guard let buffer else { throw Failure.noBuffer(status) }
        return buffer
    }

    func copy(_ buffer: CVPixelBuffer) throws -> CVPixelBuffer {
        let copy = try Self.buffer(from: sources)
        let status = VTPixelTransferSessionTransferImage(transfer, from: buffer, to: copy)
        guard status == noErr else { throw Failure.copy(status) }
        return copy
    }

    func clean(_ frame: VideoFrame, previous: [VideoFrame], next: [VideoFrame], isNew: Bool) async throws -> CVPixelBuffer {
        func wrap(_ frame: VideoFrame) throws -> VTFrameProcessorFrame {
            guard let wrapped = VTFrameProcessorFrame(buffer: frame.buffer, presentationTimeStamp: frame.time)
            else { throw Failure.badParameters }
            return wrapped
        }
        let result = VideoFrame(buffer: try Self.buffer(from: results), time: frame.time)
        guard let parameters = VTTemporalNoiseFilterParameters(
            sourceFrame: try wrap(frame), nextFrames: try next.map(wrap), previousFrames: try previous.map(wrap),
            destinationFrame: try wrap(result), filterStrength: Self.strength, hasDiscontinuity: isNew)
        else { throw Failure.badParameters }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            processor.process(parameters: parameters) { _, error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
        return result.buffer
    }
}
#endif
