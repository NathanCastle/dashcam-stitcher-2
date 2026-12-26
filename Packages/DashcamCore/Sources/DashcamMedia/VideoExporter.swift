import AVFoundation
import DashcamCore

public enum VideoExporter {
    public enum Failure: Error { case empty, notEnoughSpace(needed: Int64), interrupted }

    /// 45 Mbps at 4K, which is above the camera's own bitrate, so re-encoding costs little quality.
    static func bitRate(for size: CGSize) -> Int {
        max(12_000_000, Int(45_000_000 * size.width * size.height / (3840 * 2160)))
    }

    public static func estimatedBytes(frameCount: Int, size: CGSize) -> Int64 {
        Int64(Frames.seconds(frameCount) * Double(bitRate(for: size) + 192_000) / 8)
    }

    /// Writes an HEVC MP4, a format YouTube accepts. The destination only appears once it's complete.
    @concurrent
    public static func export(
        _ rendering: Rendering, plan: RenderPlan, to destination: URL, progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        guard plan.frameCount > 0 else { throw Failure.empty }
        let size = rendering.fullSize
        let needed = estimatedBytes(frameCount: plan.frameCount, size: size)
        let folder = destination.deletingLastPathComponent()
        if let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           free > 0, Int64(free) < needed {
            throw Failure.notEnoughSpace(needed: needed)
        }

        let files = FileManager.default
        let workFolder = try files.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        defer { try? files.removeItem(at: workFolder) }
        let work = workFolder.appending(path: "export.mp4")
        try await write(rendering, plan: plan, size: size, to: work, progress: progress)
        try Task.checkCancellation()
        if files.fileExists(atPath: destination.path) {
            _ = try files.replaceItemAt(destination, withItemAt: work)
        } else {
            try files.moveItem(at: work, to: destination)
        }
    }

    private static func write(
        _ rendering: Rendering, plan: RenderPlan, size: CGSize, to url: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let reader = try AVAssetReader(asset: rendering.asset)
        let writer = try AVAssetWriter(url: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        let videoOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: rendering.asset.tracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        videoOutput.videoComposition = rendering.videoComposition(plan: plan, renderSize: size)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: size.width,
            AVVideoHeightKey: size.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate(for: size),
                AVVideoExpectedSourceFrameRateKey: Frames.perSecond,
                AVVideoMaxKeyFrameIntervalKey: Frames.perSecond * 2,
            ],
        ])
        videoInput.expectsMediaDataInRealTime = false
        let videoSource = reader.outputProvider(for: videoOutput)
        let videoSink = writer.inputPixelBufferReceiver(for: videoInput, pixelBufferAttributes: nil)

        var audioPump: (@Sendable () async throws -> Void)?
        let audioTracks = rendering.asset.tracks(withMediaType: .audio)
        if !audioTracks.isEmpty {
            let audioOutput = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
            ])
            audioOutput.audioMix = rendering.audioMix(plan: plan)
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000,
            ])
            audioInput.expectsMediaDataInRealTime = false
            nonisolated(unsafe) let source = reader.outputProvider(for: audioOutput)
            nonisolated(unsafe) let sink = writer.inputReceiver(for: audioInput)
            audioPump = { try await pump(source, into: sink) }
        }

        try reader.start()
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        do {
            nonisolated(unsafe) let source = videoSource
            nonisolated(unsafe) let sink = videoSink
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { try await pumpVideo(source, into: sink, frameCount: plan.frameCount, progress: progress) }
                if let audioPump { group.addTask(operation: audioPump) }
                try await group.waitForAll()
            }
            guard reader.status == .completed else { throw reader.error ?? Failure.interrupted }
            writer.endSession(atSourceTime: Rendering.time(plan.frameCount))
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? Failure.interrupted }
        } catch {
            reader.cancelReading()
            if writer.status == .writing { writer.cancelWriting() }
            throw error
        }
    }

    private static func pump(
        _ source: AVAssetReaderOutput.Provider<CMReadySampleBuffer<CMSampleBuffer.DynamicContent>>,
        into sink: AVAssetWriterInput.SampleBufferReceiver
    ) async throws {
        // Even when stopping early. The writer holds back whichever of sound and picture is ahead, and one that's held back
        // doesn't notice being cancelled, so it would wait forever for the other.
        defer { sink.finish() }
        while let sample = try await source.next() {
            try Task.checkCancellation()
            try await sink.append(sample)
        }
    }

    /// Writes a constant frame rate. The reader skips frames that repeat, which happens throughout
    /// 24 fps footage, so this fills each gap with the frame before it.
    private static func pumpVideo(
        _ source: AVAssetReaderOutput.Provider<CMReadySampleBuffer<CMSampleBuffer.DynamicContent>>,
        into sink: AVAssetWriterInput.PixelBufferReceiver, frameCount: Int, progress: (Double) -> Void
    ) async throws {
        // Even when stopping early, as in `pump`.
        defer { sink.finish() }
        var next = 0
        var latest: CVReadOnlyPixelBuffer?
        func fill(upTo end: Int) async throws {
            guard let latest else { return }
            while next < end {
                try Task.checkCancellation()
                try await sink.append(latest, with: Rendering.time(next))
                next += 1
            }
        }
        while let sample = try await source.next() {
            guard case .pixelBuffer(let picture) = sample.content else { continue }
            let index = Int((sample.presentationTimeStamp.seconds * Double(Frames.perSecond)).rounded())
            try await fill(upTo: min(index, frameCount))
            latest = picture
            progress(Double(next) / Double(frameCount))
        }
        try await fill(upTo: frameCount)
    }
}
