import AVFoundation
import DashcamCore
import Vision

/// Measures how much the vehicle rocks, by following the picture from frame to frame.
public enum MotionMeter {
    private static let width = 960.0
    /// The part of the picture with distant scenery: no hood, no stamp, and less of the bent edges.
    private static let scenery = CGRect(x: 0.1, y: 0.02, width: 0.8, height: 0.74)
    /// How much of the world a dashcam's picture spans, across. Only affects how strongly pitch counts.
    private static let fieldOfView = 140.0

    /// Scores a clip every `ClipAction.step` seconds. Clips that were never driven slowly aren't decoded at all.
    @concurrent
    public static func movement(in clip: ClipStore.LoadedClip) async throws -> [Double] {
        let log = SpeedLog(url: clip.asset.url)
        let seconds = clip.videoRange.duration.seconds
        if let log, !log.speeds.contains(where: { CameraMotion.weight(speed: $0) > 0 }) {
            return Array(repeating: 0, count: Int((seconds / ClipAction.step).rounded(.up)))
        }
        return CameraMotion.scores(try await motion(in: clip)) { log?.speed(at: $0) }
    }

    static func motion(in clip: ClipStore.LoadedClip) async throws -> [CameraMotion?] {
        let size = CGSize(width: width, height: (width * clip.naturalSize.height / clip.naturalSize.width / 2).rounded() * 2)
        let reader = try AVAssetReader(asset: clip.asset)
        let output = AVAssetReaderTrackOutput(track: clip.video, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
        ])
        nonisolated(unsafe) let source = reader.outputProvider(for: output)
        try reader.start()
        defer { reader.cancelReading() }

        let start = clip.videoRange.start.seconds
        let interval = 1 / Double(CameraMotion.samplesPerSecond)
        var motion: [CameraMotion?] = []
        var previous: CVPixelBuffer?
        while let sample = try await source.next() {
            try Task.checkCancellation()
            // Half a frame early is close enough, and keeps the pace when frames don't divide evenly.
            guard sample.presentationTimeStamp.seconds - start >= Double(motion.count) * interval - 0.01 else { continue }
            guard let current = sample.withUnsafeSampleBuffer({ $0.imageBuffer.flatMap(crop) }) else { continue }
            let change = previous.flatMap { change(from: $0, to: current) }
            motion.append(change)
            previous = current
        }
        if reader.status == .failed { throw reader.error ?? ClipStore.Failure.unavailable }
        return motion
    }

    /// Copies out the scenery. Vision's own region of interest gives no result for this request.
    private static func crop(_ picture: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(picture), height = CVPixelBufferGetHeight(picture)
        let x = Int(scenery.minX * Double(width)), y = Int(scenery.minY * Double(height))
        var copy: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, Int(scenery.width * Double(width)), Int(scenery.height * Double(height)), kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &copy)
        guard let copy else { return nil }
        CVPixelBufferLockBaseAddress(picture, .readOnly)
        CVPixelBufferLockBaseAddress(copy, [])
        defer {
            CVPixelBufferUnlockBaseAddress(copy, [])
            CVPixelBufferUnlockBaseAddress(picture, .readOnly)
        }
        guard let from = CVPixelBufferGetBaseAddress(picture), let to = CVPixelBufferGetBaseAddress(copy) else { return nil }
        let fromRow = CVPixelBufferGetBytesPerRow(picture), toRow = CVPixelBufferGetBytesPerRow(copy)
        for row in 0..<CVPixelBufferGetHeight(copy) {
            memcpy(to + row * toRow, from + (row + y) * fromRow + x * 4, CVPixelBufferGetWidth(copy) * 4)
        }
        return copy
    }

    static func change(from previous: CVPixelBuffer, to current: CVPixelBuffer) -> CameraMotion? {
        let request = VNHomographicImageRegistrationRequest(targetedCVPixelBuffer: previous)
        guard (try? VNImageRequestHandler(cvPixelBuffer: current).perform([request])) != nil,
              let warp = request.results?.first?.warpTransform else { return nil }
        func moved(_ x: Float, _ y: Float) -> SIMD2<Float> {
            let point = warp * SIMD3(x, y, 1)
            return SIMD2(point.x / point.z, point.y / point.z)
        }
        // How the middle of the picture turned and shifted.
        let x = Float(CVPixelBufferGetWidth(current)) / 2, y = Float(CVPixelBufferGetHeight(current)) / 2, reach: Float = 20
        let across = moved(x + reach, y) - moved(x - reach, y)
        let along = moved(x, y + reach) - moved(x, y - reach)
        let roll = Double(atan2(across.y - along.x, across.x + along.y)) * 180 / .pi
        let pitch = Double(moved(x, y).y - y) * fieldOfView / width
        return roll.isFinite && pitch.isFinite ? CameraMotion(roll: roll, pitch: pitch) : nil
    }
}
