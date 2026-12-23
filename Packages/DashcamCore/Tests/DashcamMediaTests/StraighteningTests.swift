import AVFoundation
import CoreImage
import DashcamCore
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DashcamMedia

/// Pictures of lines that were straight before a fisheye lens bent them.
@Test(arguments: [122.0, 97]) func theWarpMakesBentLinesStraight(degrees: Double) throws {
    let size = CGSize(width: 960, height: 540), half = 480.0
    let lens = Lens(degreesAcross: degrees)
    // One horizontal line, 0.3 above the middle once straightened.
    var pixels = [UInt8](repeating: 0, count: 960 * 540)
    for y in 0..<540 {
        for x in 0..<960 {
            let point = CGPoint(x: (Double(x) + 0.5 - 480) / half, y: (Double(y) + 0.5 - 270) / half)
            if abs(lens.straightened(point).y + 0.3) < 0.012 { pixels[y * 960 + x] = 255 }
        }
    }
    let image = CIImage(
        bitmapData: Data(pixels), bytesPerRow: 960, size: size, format: .L8, colorSpace: nil)
    let bounds = CGRect(origin: .zero, size: size)
    let warp = LensWarp(middle: CGPoint(x: 480, y: 270), bend: lens.halfAngle / half, picture: bounds)
    var result = [UInt8](repeating: 0, count: 960 * 540 * 4)
    CIContext(options: [.workingColorSpace: NSNull()]).render(
        warp.apply(to: image, frame: bounds, height: 540), toBitmap: &result, rowBytes: 960 * 4, bounds: bounds,
        format: .RGBA8, colorSpace: nil)
    for x in stride(from: 100, through: 860, by: 40) {
        let rows = (0..<540).filter { result[($0 * 960 + x) * 4] > 127 }
        try #require(!rows.isEmpty)
        let middle = Double(rows.reduce(0, +)) / Double(rows.count) + 0.5
        #expect(abs(middle - (270 - 0.3 * half)) < 1.5, "at \(x): \(middle)")
    }
}

@Test func straighteningFillsTheFrameAndTheMiniView() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    var project = try await fixture.project()
    project.split(at: 60)
    project.update(project.segments[1].id) {
        $0.showsMini = true
        $0.mini = MiniFrame(x: 0.3, y: 0.3, scale: 0.4)
        $0.annotations = [.init(kind: .block, region: Region(x: 0.8, y: 0.1, width: 0.1, height: 0.1))]
    }
    project.straightening.isOn = true
    for method in StampRemoval.Method.allCases {
        project.stampRemoval.method = method
        let (rendering, plan) = try await fixture.rendering(project)
        let generator = AVAssetImageGenerator(asset: rendering.asset)
        generator.videoComposition = rendering.videoComposition(plan: plan, renderSize: CGSize(width: 640, height: 360))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: 2.5, preferredTimescale: 600)).image
        for (x, y) in [(0.31, 0.31), (0.69, 0.31), (0.31, 0.69), (0.69, 0.69), (0.5, 0.5)] {
            let pixel = try color(in: image, x: x, y: y)
            #expect(pixel[2] > 150 && pixel[0] < 100, "\(method) \(x) \(y): \(pixel)")
        }
        #expect(try color(in: image, x: 0.85, y: 0.15).allSatisfy { $0 < 12 })
        for (x, y) in [(0.28, 0.5), (0.72, 0.5), (0.5, 0.28), (0.5, 0.72), (0.005, 0.005), (0.995, 0.995), (0.005, 0.995)] {
            let pixel = try color(in: image, x: x, y: y)
            #expect(pixel[0] > 150 && pixel[2] < 100, "\(method) \(x) \(y): \(pixel)")
        }
    }
}

/// Set `STRAIGHTEN_CLIPS` to clips' paths, separated by colons, and `STRAIGHTEN_OUT` to a folder, to save frames to look
/// at and print how fast each clip renders.
@Test(.enabled(if: ProcessInfo.processInfo.environment["STRAIGHTEN_CLIPS"] != nil))
func showStraightened() async throws {
    let environment = ProcessInfo.processInfo.environment
    let output = URL(filePath: try #require(environment["STRAIGHTEN_OUT"]))
    for path in try #require(environment["STRAIGHTEN_CLIPS"]).split(separator: ":") {
        let file = URL(filePath: String(path))
        let name = try #require(ClipName(filename: file.lastPathComponent))
        let camera = try #require(name.camera)
        let root = FootageRoot(name: file.lastPathComponent, bookmark: Data())
        let store = ClipStore()
        await store.setRoot(root.id, url: file)
        var project = Project()
        let clip = Clip(location: ClipLocation(rootID: root.id, path: ""), frameCount: 900, hasAudio: false)
        project.add([Moment(start: name.start, utcOffset: name.utcOffset, clips: [camera: clip])], roots: [root])
        for (label, isOn, strength, method) in [
            ("off", false, 1.0, StampRemoval.Method.off), ("full", true, 1, .off), ("half", true, 0.5, .off),
            ("blur", true, 1, .blur), ("crop", true, 1, .crop),
        ] {
            project.straightening.isOn = isOn
            project.straightening.strength = strength
            project.stampRemoval.method = method
            let plan = RenderPlan(project: project)
            let rendering = try await Rendering.make(media: .init(plan: plan), project: project, store: store)
            let composition = rendering.videoComposition(plan: plan, renderSize: CGSize(width: 1920, height: 1080))
            let generator = AVAssetImageGenerator(asset: rendering.asset)
            generator.videoComposition = composition
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            let image = try await generator.image(at: CMTime(seconds: 20, preferredTimescale: 600)).image
            let target = output.appending(path: "\(file.deletingPathExtension().lastPathComponent)-\(label).png")
            let writer = try #require(CGImageDestinationCreateWithURL(target as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(writer, image, nil)
            #expect(CGImageDestinationFinalize(writer))

            let reader = try AVAssetReader(asset: rendering.asset)
            reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(value: 10, timescale: 1))
            let frames = AVAssetReaderVideoCompositionOutput(
                videoTracks: try await rendering.asset.loadTracks(withMediaType: .video), videoSettings: nil)
            frames.videoComposition = composition
            reader.add(frames)
            let start = ContinuousClock.now
            reader.startReading()
            var count = 0
            while frames.copyNextSampleBuffer() != nil { count += 1 }
            let seconds = (ContinuousClock.now - start) / .seconds(1)
            print("\(target.lastPathComponent): \(Int(Double(count) / seconds)) frames per second")
        }
    }
}
