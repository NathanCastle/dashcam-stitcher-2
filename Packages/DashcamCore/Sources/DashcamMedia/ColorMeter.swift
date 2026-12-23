import AVFoundation
import DashcamCore

/// Measures how dark and bright each camera's footage is, from a few stills spread over each drive.
public actor ColorMeter {
    /// By position in the project's moments.
    public typealias Levels = [Int: [Camera: ColorLevels]]

    private static let stillsPerDrive = 16

    private let store: ClipStore
    /// By the clips measured together.
    private var measured: [[ClipLocation]: ColorLevels] = [:]

    public init(store: ClipStore) {
        self.store = store
    }

    /// Leaves out footage that can't be read.
    public func levels(for project: Project) async -> Levels {
        var levels: Levels = [:]
        for drive in project.drives {
            for camera in project.cameras {
                let clips = drive.compactMap { index in project.moments[index].clips[camera].map { (index, $0) } }
                guard !clips.isEmpty, !Task.isCancelled else { continue }
                let key = clips.map(\.1.location)
                if measured[key] == nil { measured[key] = await measure(clips.map(\.1)) }
                guard let found = measured[key] else { continue }
                for (index, _) in clips { levels[index, default: [:]][camera] = found }
            }
        }
        return levels
    }

    private func measure(_ clips: [Clip]) async -> ColorLevels? {
        let total = clips.reduce(0) { $0 + $1.frameCount }
        var stills: [(ClipLocation, Double)] = []
        for number in 0..<Self.stillsPerDrive {
            var frame = (2 * number + 1) * total / (2 * Self.stillsPerDrive)
            for clip in clips {
                if frame < clip.frameCount { stills.append((clip.location, Frames.seconds(frame))); break }
                frame -= clip.frameCount
            }
        }
        let histogram = await withTaskGroup(of: [Int]?.self) { group in
            var waiting = stills.makeIterator()
            func startNext() {
                guard let (location, second) = waiting.next() else { return }
                group.addTask { await self.histogram(at: location, second: second) }
            }
            for _ in 0..<4 { startNext() }
            var sum = [Int](repeating: 0, count: 256)
            for await still in group {
                if let still { for index in sum.indices { sum[index] += still[index] } }
                startNext()
            }
            return sum
        }
        return Task.isCancelled ? nil : ColorLevels(histogram: histogram)
    }

    private nonisolated func histogram(at location: ClipLocation, second: Double) async -> [Int]? {
        guard !Task.isCancelled, let clip = try? await store.clip(at: location) else { return nil }
        let generator = AVAssetImageGenerator(asset: clip.asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        // Allow the nearest keyframe, so only one frame is read and decoded.
        generator.requestedTimeToleranceBefore = CMTime(value: 2, timescale: 1)
        generator.requestedTimeToleranceAfter = CMTime(value: 2, timescale: 1)
        guard let image = try? await generator.image(at: CMTime(seconds: second, preferredTimescale: 600)).image
        else { return nil }
        return Self.histogram(of: image)
    }

    static func histogram(of image: CGImage) -> [Int]? {
        let (width, height) = (image.width, image.height)
        // Drawn in its own colour space, so the numbers are the ones stored in the video.
        guard let space = image.colorSpace, space.model == .rgb, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var histogram = [Int](repeating: 0, count: 256)
        // The bottom has the bonnet and the dashcam's stamp, which say nothing about the light.
        for index in 0..<(height * 85 / 100 * width) {
            let pixel = pixels + index * 4
            let brightness = 0.2126 * Double(pixel[0]) + 0.7152 * Double(pixel[1]) + 0.0722 * Double(pixel[2])
            histogram[min(Int(brightness.rounded()), 255)] += 1
        }
        return histogram
    }
}
