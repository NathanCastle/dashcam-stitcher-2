import AVFoundation
import DashcamCore

/// Makes small stills for the timeline and import list, a few at a time so playback stays smooth.
public actor ThumbnailLoader {
    private struct Key: Hashable {
        let location: ClipLocation
        let second: Int
    }

    private static let maximumConcurrent = 3
    private static let maximumCached = 3000

    private let store: ClipStore
    private var cache: [Key: CGImage] = [:]
    private var cacheOrder: [Key] = []
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init(store: ClipStore) {
        self.store = store
    }

    public func thumbnail(at location: ClipLocation, second: Int) async -> CGImage? {
        let key = Key(location: location, second: second)
        if let image = cache[key] { return image }
        await acquire()
        defer { release() }
        if let image = cache[key] { return image }
        // The view may have scrolled away while this waited.
        guard !Task.isCancelled, let clip = try? await store.clip(at: location) else { return nil }

        let generator = AVAssetImageGenerator(asset: clip.asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        // Allow the nearest keyframe, so only one frame is read and decoded.
        generator.requestedTimeToleranceBefore = CMTime(value: 2, timescale: 1)
        generator.requestedTimeToleranceAfter = CMTime(value: 2, timescale: 1)
        guard let image = try? await generator.image(at: CMTime(value: CMTimeValue(second), timescale: 1)).image
        else { return nil }
        if cache.updateValue(image, forKey: key) == nil { cacheOrder.append(key) }
        if cacheOrder.count > Self.maximumCached {
            for old in cacheOrder.prefix(Self.maximumCached / 4) { cache[old] = nil }
            cacheOrder.removeFirst(Self.maximumCached / 4)
        }
        return image
    }

    private func acquire() async {
        if running < Self.maximumConcurrent {
            running += 1
        } else {
            await withCheckedContinuation { waiting.append($0) }
        }
    }

    /// Hands the slot to the newest request, which is most likely still on screen.
    private func release() {
        if let next = waiting.popLast() { next.resume() } else { running -= 1 }
    }
}
