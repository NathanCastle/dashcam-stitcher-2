import AVFoundation
import DashcamCore
import Synchronization
import Testing
import VideoToolbox
@testable import DashcamMedia

/// Stands in for the system's filter, which most Macs don't have. Turns everything grey and notes what it was given.
private final class GreyFilter: NoiseFilter {
    struct Call: Equatable, Sendable {
        let frame: Int
        let previous: [Int]
        let next: [Int]
        let isNew: Bool
    }

    let previousCount = 2
    let nextCount = 1
    let calls = Mutex<[Call]>([])
    let fails: Bool

    init(fails: Bool = false) { self.fails = fails }

    func copy(_ buffer: CVPixelBuffer) throws -> CVPixelBuffer { buffer }

    func clean(_ frame: VideoFrame, previous: [VideoFrame], next: [VideoFrame], isNew: Bool) async throws -> CVPixelBuffer {
        func number(_ frame: VideoFrame) -> Int { Int((frame.time.seconds * 30).rounded()) }
        calls.withLock {
            $0.append(Call(frame: number(frame), previous: previous.map(number), next: next.map(number), isNew: isNew))
        }
        if fails { throw CancellationError() }
        // Smaller than the source, like a filter that can't handle full-size pictures.
        var made: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, 160, 90, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        let grey = try #require(made)
        CVPixelBufferLockBaseAddress(grey, [])
        for plane in 0..<2 {
            memset(
                CVPixelBufferGetBaseAddressOfPlane(grey, plane), 128,
                CVPixelBufferGetBytesPerRowOfPlane(grey, plane) * CVPixelBufferGetHeightOfPlane(grey, plane))
        }
        CVPixelBufferUnlockBaseAddress(grey, [])
        return grey
    }
}

/// These share the filter's replacement, so they take turns.
@Suite(.serialized) struct NoiseReducerTests {
    private func use(_ filter: GreyFilter) { NoiseReducer.makeFilter.withLock { $0 = { filter } } }
    private func stop() { NoiseReducer.makeFilter.withLock { $0 = nil } }

    private func rendering(_ fixture: Fixture) async throws -> (Rendering, RenderPlan) {
        try await fixture.addClip("121826_155740_261218_115740_02A.MP4", frames: 30, rate: 30, luma: 81, cb: 90, cr: 240)
        var project = try await fixture.importAll()
        project.noiseReduction.isOn = true
        return try await fixture.rendering(project)
    }

    @Test func exportCleansEveryFrameInOrder() async throws {
        let fixture = try Fixture(), filter = GreyFilter()
        defer { fixture.cleanUp(); stop() }
        use(filter)
        let (rendering, plan) = try await rendering(fixture)
        let output = fixture.folder.appending(path: "out.mp4")
        try await VideoExporter.export(rendering, plan: plan, to: output) { _ in }

        let calls = filter.calls.withLock(\.self)
        #expect(calls.map(\.frame) == Array(0..<30))
        // The first has nothing before it, so it's compared with the one after.
        #expect(calls.first == .init(frame: 0, previous: [], next: [1], isNew: true))
        #expect(calls.dropFirst(2).allSatisfy { $0.previous == [$0.frame - 2, $0.frame - 1] && $0.next.isEmpty && !$0.isNew })

        let image = try await AVAssetImageGenerator(asset: AVURLAsset(url: output)).image(at: CMTime(value: 1, timescale: 2)).image
        for (x, y) in [(0.5, 0.5), (0.05, 0.05), (0.95, 0.95)] {
            let pixel = try color(in: image, x: x, y: y)
            #expect(abs(pixel[0] - pixel[2]) < 12 && pixel[0] > 90 && pixel[0] < 170)
        }
    }

    @Test func aPausedPictureIsComparedWithTheOnesAroundIt() async throws {
        let fixture = try Fixture(), filter = GreyFilter()
        defer { fixture.cleanUp(); stop() }
        use(filter)
        let (rendering, plan) = try await rendering(fixture)
        let generator = AVAssetImageGenerator(asset: rendering.asset)
        generator.videoComposition = rendering.videoComposition(plan: plan, renderSize: CGSize(width: 320, height: 180))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(value: 15, timescale: 30)).image
        #expect(filter.calls.withLock(\.self).last == .init(frame: 15, previous: [13, 14], next: [16], isNew: true))
        let pixel = try color(in: image, x: 0.5, y: 0.5)
        #expect(abs(pixel[0] - pixel[2]) < 12)
    }

    @Test func aFailingFilterLeavesThePictureAlone() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp(); stop() }
        use(GreyFilter(fails: true))
        let (rendering, plan) = try await rendering(fixture)
        let output = fixture.folder.appending(path: "out.mp4")
        try await VideoExporter.export(rendering, plan: plan, to: output) { _ in }
        let image = try await AVAssetImageGenerator(asset: AVURLAsset(url: output)).image(at: CMTime(value: 1, timescale: 2)).image
        let pixel = try color(in: image, x: 0.5, y: 0.5)
        #expect(pixel[0] > 150 && pixel[2] < 100)
    }

    /// Only checks anything on a Mac with the real filter.
    @Test(.enabled(if: VTTemporalNoiseFilterConfiguration.isSupported))
    func theSystemsFilterWorks() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let (rendering, _) = try await rendering(fixture)
        let video = try #require(rendering.asset.tracks(withMediaType: .video).first)
        #expect(video.timeRange.duration.seconds == 1)
        let name = "DCIM/121826_155740_261218_115740_02A.MP4"
        let clip = try await fixture.store.clip(at: ClipLocation(rootID: fixture.root.id, path: name))
        let reducer = NoiseReducer()
        for number in 10..<13 {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(
                nil, 1920, 1080, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
            let frame = VideoFrame(buffer: try #require(made), time: CMTime(value: CMTimeValue(number), timescale: 30))
            #expect(await reducer.clean(frame, of: FrameSource(clip: clip, shift: .zero), track: 1) != nil)
        }
    }
}
