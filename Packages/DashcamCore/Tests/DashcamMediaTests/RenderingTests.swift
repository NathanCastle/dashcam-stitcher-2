import AVFoundation
import DashcamCore
import Testing
@testable import DashcamMedia

/// Small solid-colour clips: camera A is red, camera B is blue.
private struct Fixture {
    let folder: URL
    let root: FootageRoot
    let store = ClipStore()

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "dashcam-tests-\(UUID())")
        try FileManager.default.createDirectory(at: folder.appending(path: "DCIM"), withIntermediateDirectories: true)
        root = FootageRoot(name: "Card", bookmark: Data())
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    func addClip(_ name: String, frames: Int, rate: Int32, luma: UInt8, cb: UInt8, cr: UInt8) async throws {
        let writer = try AVAssetWriter(url: folder.appending(path: "DCIM/\(name)"), fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
        ])
        let sink = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: nil)
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<frames {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(
                nil, 320, 180, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
            nonisolated(unsafe) let pixels = try #require(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            memset(CVPixelBufferGetBaseAddressOfPlane(pixels, 0), Int32(luma), CVPixelBufferGetBytesPerRowOfPlane(pixels, 0) * 180)
            let chroma = try #require(CVPixelBufferGetBaseAddressOfPlane(pixels, 1)).assumingMemoryBound(to: UInt8.self)
            for index in 0..<(CVPixelBufferGetBytesPerRowOfPlane(pixels, 1) * 90) { chroma[index] = index.isMultiple(of: 2) ? cb : cr }
            CVPixelBufferUnlockBaseAddress(pixels, [])
            try await sink.append(CVReadOnlyPixelBuffer(unsafeBuffer: pixels), with: CMTime(value: CMTimeValue(frame), timescale: rate))
        }
        sink.finish()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: rate))
        await writer.finishWriting()
        #expect(writer.status == .completed)
    }

    /// Two seconds of B alone, then a pair where A (30 fps) outlasts B (24 fps).
    func project() async throws -> Project {
        try await addClip("121826_155738_261218_115738_01B.MP4", frames: 48, rate: 24, luma: 41, cb: 240, cr: 110)
        try await addClip("121826_155740_261218_115740_02A.MP4", frames: 60, rate: 30, luma: 81, cb: 90, cr: 240)
        try await addClip("121826_155740_261218_115740_03B.MP4", frames: 36, rate: 24, luma: 41, cb: 240, cr: 110)
        await store.setRoot(root.id, url: folder)
        let found = FootageLibrary.organize(try await FootageScanner.scan(folder, rootID: root.id))
        let (moments, unreadable) = try await store.inspect(found.flatMap(\.moments)) { _ in }
        #expect(unreadable == 0)
        var project = Project()
        project.add(moments, roots: [root])
        return project
    }

    func rendering(_ project: Project) async throws -> (Rendering, RenderPlan) {
        let plan = RenderPlan(project: project)
        return (try await Rendering.make(media: .init(plan: plan), project: project, store: store), plan)
    }
}

/// Which camera's colour is at a point of a frame, given as fractions.
private func camera(in image: CGImage, x: Double, y: Double) throws -> Camera? {
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = try #require(CGContext(
        data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let (width, height) = (Double(image.width), Double(image.height))
    context.draw(image, in: CGRect(x: -x * width, y: -(1 - y) * height, width: width, height: height))
    if pixel[0] > 150, pixel[2] < 100 { return .a }
    if pixel[2] > 150, pixel[0] < 100 { return .b }
    return nil
}

@Test func scansAndInspectsClips() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let project = try await fixture.project()
    #expect(project.moments.map(\.frameCount) == [60, 60])
    #expect(project.moments[1].clips[.b]?.frameCount == 45)
    #expect(project.segments.count == 1)
}

@Test func unreadableClipsAreCountedNotFatal() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    try Data("not a video".utf8).write(to: fixture.folder.appending(path: "121826_150000_261218_110000_09A.MP4"))
    await fixture.store.setRoot(fixture.root.id, url: fixture.folder)
    let found = FootageLibrary.organize(try await FootageScanner.scan(fixture.folder, rootID: fixture.root.id))
    let result = try await fixture.store.inspect(found.flatMap(\.moments)) { _ in }
    #expect(result.moments.isEmpty)
    #expect(result.unreadable == 1)
}

@Test func splittingAndLayoutChangesReuseTheMedia() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    var project = try await fixture.project()
    let before = Rendering.MediaLayout(plan: RenderPlan(project: project))
    project.split(at: 70)
    project.update(project.segments[1].id) { $0.fullscreen = .b }
    #expect(Rendering.MediaLayout(plan: RenderPlan(project: project)) == before)
    project.duplicate(project.segments[1].id)
    #expect(Rendering.MediaLayout(plan: RenderPlan(project: project)) != before)
}

@Test func exportMatchesThePlan() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    var project = try await fixture.project()
    // B alone (2 s) | A with mini B (2 s) | the same 2 s flipped, mini at top left
    project.split(at: 60)
    project.update(project.segments[1].id) { $0.showsMini = true }
    let duplicate = project.duplicate(project.segments[1].id)
    let copy = try #require(duplicate)
    project.update(copy) {
        $0.fullscreen = .b
        $0.mini = MiniFrame(x: 0, y: 0, scale: 0.3)
    }
    let (rendering, plan) = try await fixture.rendering(project)
    let output = fixture.folder.appending(path: "out.mp4")
    try await VideoExporter.export(rendering, plan: plan, to: output) { _ in }

    let asset = AVURLAsset(url: output)
    let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
    #expect(try await track.load(.naturalSize) == CGSize(width: 320, height: 180))
    #expect(try await asset.load(.duration).seconds == 6)

    // Constant frame rate, even though half the footage is 24 fps.
    let reader = try AVAssetReader(asset: asset)
    let samples = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    let provider = reader.outputProvider(for: samples)
    try reader.start()
    var times: [Int] = []
    while let sample = try await provider.next() {
        guard case .dataBuffer = sample.content else { continue } // Skip empty marker samples.
        times.append(Int((sample.presentationTimeStamp.seconds * 30).rounded()))
    }
    #expect(times.sorted() == Array(0..<180))

    let generator = AVAssetImageGenerator(asset: asset)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    func cameras(at seconds: Double) async throws -> [Camera?] {
        let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        return try [(0.5, 0.5), (0.85, 0.85), (0.15, 0.15)].map { try camera(in: image, x: $0.0, y: $0.1) }
    }
    #expect(try await cameras(at: 1) == [.b, .b, .b])
    #expect(try await cameras(at: 2.5) == [.a, .b, .a])
    #expect(try await cameras(at: 3.8) == [.a, .a, .a]) // B has ended, so the mini view is gone.
    #expect(try await cameras(at: 4.5) == [.b, .b, .a])
    #expect(try await cameras(at: 5.8) == [.a, .a, .a]) // B has ended, so A fills in.
}

@Test func cancelledExportLeavesNothingBehind() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let (rendering, plan) = try await fixture.rendering(try await fixture.project())
    let output = fixture.folder.appending(path: "out.mp4")
    let task = Task { try await VideoExporter.export(rendering, plan: plan, to: output) { _ in } }
    task.cancel()
    await #expect(throws: (any Error).self) { try await task.value }
    #expect(!FileManager.default.fileExists(atPath: output.path))
}
