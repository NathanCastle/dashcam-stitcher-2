import AVFoundation
import DashcamCore
import FoundationModels

/// Looks for water on the trail ahead, using Apple's on-device model.
///
/// It takes about two seconds per picture, and handles one at a time: requests made together mostly fail.
@available(macOS 27, iOS 27, *)
public struct WaterSpotter: Sendable {
    /// The trail ahead, without the sky or the stamp. The model misses much more when it sees the whole picture.
    private static let ground = CGRect(x: 0.1, y: 0.417, width: 0.8, height: 0.509)
    private static let pictureWidth = 1024.0

    private let model: SystemLanguageModel

    /// Nil when Apple Intelligence is off, or its model can't see pictures on this device.
    public init?() {
        // Pictures are only described, never published, and rough ground shouldn't trip the stricter filter.
        model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        guard model.isAvailable, model.capabilities.contains(.vision) else { return nil }
    }

    /// The start of each `ClipAction.waterStep` with water in it. Skips fast driving, and doesn't look twice while stopped.
    @concurrent
    public func water(in clip: ClipStore.LoadedClip) async throws -> [Double] {
        let log = SpeedLog(url: clip.asset.url)
        let generator = AVAssetImageGenerator(asset: clip.asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: Self.pictureWidth / Self.ground.width, height: 0)
        // Any nearby frame will do, and the closest key frame is quickest.
        generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)

        let start = clip.videoRange.start.seconds, length = clip.videoRange.duration.seconds
        var water: [Double] = []
        var last: (time: Double, isWet: Bool)?
        for time in stride(from: 0, to: length, by: ClipAction.waterStep) {
            try Task.checkCancellation()
            // Look in the middle of the stretch it speaks for.
            let middle = min(time + ClipAction.waterStep / 2, length)
            if CameraMotion.weight(speed: log?.speed(at: middle)) == 0 { last = nil; continue }
            let isWet: Bool
            if let last, let log, stride(from: last.time, through: middle, by: 1).allSatisfy({ (log.speed(at: $0) ?? 1) < 0.5 }) {
                isWet = last.isWet
            } else {
                let picture = try await generator.image(at: CMTime(seconds: start + middle, preferredTimescale: 600)).image
                isWet = try await hasWater(in: Self.crop(picture))
            }
            last = (middle, isWet)
            if isWet { water.append(time) }
        }
        return water
    }

    static func crop(_ picture: CGImage) -> CGImage {
        let width = Double(picture.width), height = Double(picture.height)
        let area = CGRect(
            x: ground.minX * width, y: ground.minY * height, width: ground.width * width, height: ground.height * height)
        return picture.cropping(to: area.integral) ?? picture
    }

    @Generable
    enum Amount { case none, little, lots }

    /// The wording matters. On 40 labelled trail pictures this found 17 of 18 with water, and was wrong about 1 of 22
    /// without. Asking about mud and rocks as well found fewer, and saying most trails are dry made it miss most water.
    @Generable
    struct Ground {
        @Guide(description: """
            Puddles, ponds, streams or flooded ruts on or beside the trail. Water looks dark or shiny and smooth, \
            and mirrors the trees
            """)
        var water: Amount
    }

    func hasWater(in picture: CGImage) async throws -> Bool {
        var attempt = 0
        while true {
            // A new session each time, because every picture stays in a session's limited memory.
            let session = LanguageModelSession(model: model, instructions: """
                You inspect the ground in photos taken from a vehicle driving on a forest trail. Look closely at \
                the trail surface and its edges.
                """)
            do {
                let ground = try await session.respond(
                    generating: Ground.self, options: GenerationOptions(samplingMode: .greedy)
                ) {
                    "Inspect the ground."
                    Attachment(picture)
                }.content
                return ground.water != .none
            } catch {
                try Task.checkCancellation()
                // The model is shared with the whole system, so it can be busy for a moment.
                attempt += 1
                guard attempt < 3 else { throw error }
                try await Task.sleep(for: .seconds(2 * attempt))
            }
        }
    }
}
