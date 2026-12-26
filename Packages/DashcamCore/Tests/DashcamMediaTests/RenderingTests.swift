import AVFoundation
import DashcamCore
import ImageIO
import Testing
@testable import DashcamMedia

/// Small solid-colour clips: camera A is red, camera B is blue.
struct Fixture {
    let folder: URL
    let root: FootageRoot
    let store = ClipStore()

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "dashcam-tests-\(UUID())")
        try FileManager.default.createDirectory(at: folder.appending(path: "DCIM"), withIntermediateDirectories: true)
        root = FootageRoot(name: "Card", bookmark: Data())
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    @MainActor private static var lastWrite: Task<Void, any Error>?

    /// Writes one clip at a time across all tests. Encoders that start together sometimes stall forever.
    @MainActor
    func addClip(_ name: String, frames: Int, rate: Int32, luma: UInt8, cb: UInt8, cr: UInt8, type: AVFileType = .mp4, recorded: Date? = nil) async throws {
        let previous = Self.lastWrite
        let write = Task {
            _ = await previous?.result
            try await writeClip(name, frames: frames, rate: rate, luma: luma, cb: cb, cr: cr, type: type, recorded: recorded)
        }
        Self.lastWrite = write
        try await write.value
    }

    @concurrent
    private func writeClip(_ name: String, frames: Int, rate: Int32, luma: UInt8, cb: UInt8, cr: UInt8, type: AVFileType, recorded: Date?) async throws {
        let file = folder.appending(path: "DCIM/\(name)")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let writer = try AVAssetWriter(url: file, fileType: type)
        if let recorded {
            let date = AVMutableMetadataItem()
            date.identifier = .commonIdentifierCreationDate
            date.value = recorded.ISO8601Format() as NSString
            writer.metadata = [date]
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
            // Dashcams say this too. Without it, players guess.
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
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
        return try await importAll()
    }

    /// Finds and adds everything, like the app does.
    func importAll() async throws -> Project {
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

/// The colour at a point of a frame, given as fractions.
func color(in image: CGImage, x: Double, y: Double) throws -> [Int] {
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = try #require(CGContext(
        data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let (width, height) = (Double(image.width), Double(image.height))
    context.draw(image, in: CGRect(x: -x * width, y: -(1 - y) * height, width: width, height: height))
    return pixel[..<3].map(Int.init)
}

@Test func annotationsAreDrawnWithoutChangingTheRest() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    var project = try await fixture.project()
    project.split(at: 60)
    project.update(project.segments[1].id) { $0.showsMini = true }

    func frames(_ project: Project, at seconds: [Double]) async throws -> [CGImage] {
        let (rendering, plan) = try await fixture.rendering(project)
        let output = fixture.folder.appending(path: "\(UUID()).mp4")
        try await VideoExporter.export(rendering, plan: plan, to: output) { _ in }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: output))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var images: [CGImage] = []
        for time in seconds {
            images.append(try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image)
        }
        return images
    }

    let plain = try await frames(project, at: [1, 2.5])
    project.update(project.segments[1].id) {
        $0.annotations = [
            .init(kind: .block, region: Region(x: 0, y: 0, width: 0.25, height: 0.25)),
            // Straddles the edge of the mini view, so red and blue mix.
            .init(kind: .blur, region: Region(x: 0.6, y: 0.75, width: 0.2, height: 0.2)),
            .init(kind: .text("HHHH"), region: Region(x: 0.3, y: 0.3, width: 0.4, height: 0.3)),
        ]
    }
    let drawn = try await frames(project, at: [1, 2.5])

    // Outside the annotations nothing moves or changes colour, including where a segment has none.
    for (image, x, y) in [(0, 0.1, 0.1), (0, 0.9, 0.9), (1, 0.1, 0.9), (1, 0.9, 0.1), (1, 0.85, 0.9)] {
        let (before, after) = (try color(in: plain[image], x: x, y: y), try color(in: drawn[image], x: x, y: y))
        #expect(zip(before, after).allSatisfy { abs($0 - $1) <= 6 }, "\(before) became \(after)")
    }
    #expect(try color(in: drawn[1], x: 0.1, y: 0.1).allSatisfy { $0 < 12 })
    #expect(try color(in: drawn[1], x: 0.1, y: 0.35)[0] > 150)
    let edge = try color(in: drawn[1], x: 0.6975, y: 0.85)
    #expect(edge[0] > 60 && edge[2] > 60)
    let label = try stride(from: 0.32, to: 0.68, by: 0.005).map { try color(in: drawn[1], x: $0, y: 0.42) }
    #expect(label.contains { $0.allSatisfy { $0 > 180 } })
}

@Test func croppingStaysInsideTheMiniView() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    var project = try await fixture.project()
    project.split(at: 60)
    project.update(project.segments[1].id) {
        $0.showsMini = true
        $0.mini = MiniFrame(x: 0.3, y: 0.3, scale: 0.4)
    }
    project.stampRemoval.method = .crop
    let (rendering, plan) = try await fixture.rendering(project)
    let generator = AVAssetImageGenerator(asset: rendering.asset)
    generator.videoComposition = rendering.videoComposition(plan: plan, renderSize: CGSize(width: 640, height: 360))
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let image = try await generator.image(at: CMTime(seconds: 2.5, preferredTimescale: 600)).image
    for (x, y) in [(0.31, 0.31), (0.69, 0.31), (0.31, 0.69), (0.69, 0.69)] {
        #expect(try camera(in: image, x: x, y: y) == .b)
    }
    for (x, y) in [(0.28, 0.5), (0.72, 0.5), (0.5, 0.28), (0.5, 0.72), (0.02, 0.02), (0.98, 0.98)] {
        #expect(try camera(in: image, x: x, y: y) == .a)
    }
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

@Test func threeCamerasInFoldersExport() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    // Front is red, rear is blue, and the cabin is red but ends early.
    try await fixture.addClip("Normal/Front/NO20230115-143022-000123F.mp4", frames: 60, rate: 30, luma: 81, cb: 90, cr: 240)
    try await fixture.addClip("Normal/Rear/NO20230115-143022-000124.mov", frames: 60, rate: 30, luma: 41, cb: 240, cr: 110, type: .mov)
    try await fixture.addClip("Normal/Cabin/NO20230115-143023-000125.mp4", frames: 30, rate: 30, luma: 81, cb: 90, cr: 240)
    var project = try await fixture.importAll()
    #expect(project.moments.count == 1)
    #expect(project.cameras == [.front, .rear, .interior])
    project.update(project.segments[0].id) { $0.fullscreen = .rear; $0.showsMini = true; $0.miniCamera = .interior }

    let (rendering, plan) = try await fixture.rendering(project)
    let output = fixture.folder.appending(path: "out.mp4")
    try await VideoExporter.export(rendering, plan: plan, to: output) { _ in }
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: output))
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    func cameras(at seconds: Double) async throws -> [Camera?] {
        let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        return try [(0.5, 0.5), (0.85, 0.85)].map { try camera(in: image, x: $0.0, y: $0.1) }
    }
    #expect(try await cameras(at: 0.5) == [.b, .a]) // The helper calls blue "b" and red "a".
    #expect(try await cameras(at: 1.8) == [.b, .b])
}

@Test func clipsWithoutDatesAreOpenedAndOrdered() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    // Dated here because other tests' clips can be written between these, which would look like a gap in the drive.
    let start = Date.now
    for (name, offset) in [("GRMN0001.MP4", 0.0), ("GRMN0002.MP4", 2)] {
        try await fixture.addClip(
            name, frames: 60, rate: 30, luma: 81, cb: 90, cr: 240, recorded: start.addingTimeInterval(offset))
    }
    let clips = try await FootageScanner.scan(fixture.folder, rootID: fixture.root.id)
    #expect(clips.map(\.location.path) == ["DCIM/GRMN0001.MP4", "DCIM/GRMN0002.MP4"])
    #expect(clips.allSatisfy { $0.camera == .main && $0.duration == 2 })
    #expect(clips.map(\.start) == clips.map(\.start).sorted())
    #expect(FootageLibrary.organize(clips)[0].drives.count == 1)

    // Once anything has a dashcam name, these are taken for unrelated videos.
    try await fixture.addClip("20230115_143022_F.MP4", frames: 30, rate: 30, luma: 81, cb: 90, cr: 240)
    #expect(try await FootageScanner.scan(fixture.folder, rootID: fixture.root.id).map(\.camera) == [.front])
}

@Test func recordingTimeAllowsForCameraHabits() throws {
    let start = Date(timeIntervalSince1970: 1_700_000_000)
    let zone = try #require(TimeZone(secondsFromGMT: -4 * 3600))
    func recording(_ created: Date?, _ modified: Date?) -> FootageScanner.Recording? {
        .init(created: created, modified: modified, duration: 60, timeZone: zone)
    }
    let end = start.addingTimeInterval(60)
    #expect(recording(start, end)?.start == start)
    #expect(recording(end, end)?.start == start)
    #expect(recording(end, end.addingTimeInterval(8 * 3600))?.start == start)
    #expect(recording(nil, end)?.start == start)
    #expect(recording(Date(timeIntervalSince1970: 0), end)?.start == start)
    #expect(recording(start, end)?.utcOffset == -4 * 3600)
    #expect(recording(start, start.addingTimeInterval(4 * 3600 + 60))?.utcOffset == 0)
    #expect(recording(nil, nil) == nil)
}

/// The real clips this app was made for. They're too large for git, so this only runs where they exist.
private let samples = URL(filePath: #filePath).appending(path: "../../../../../example_footage").standardizedFileURL

@Test(.enabled(if: FileManager.default.fileExists(atPath: samples.path)))
func sampleFootageImports() async throws {
    let root = FootageRoot(name: "Samples", bookmark: Data())
    let store = ClipStore()
    await store.setRoot(root.id, url: samples)
    let days = FootageLibrary.organize(try await FootageScanner.scan(samples, rootID: root.id))
    #expect(days.count == 1)
    #expect(days[0].drives.count == 1)
    #expect(days[0].moments.map { Set($0.clips.keys) } == [[.b], [.a, .b]])
    #expect(days[0].moments[0].start == Date(timeIntervalSince1970: 1_797_609_401)) // 15:56:41 UTC
    #expect(days[0].moments.allSatisfy { $0.utcOffset == -4 * 3600 })

    let (moments, unreadable) = try await store.inspect(days[0].moments) { _ in }
    #expect(unreadable == 0)
    var project = Project()
    project.add(moments, roots: [root])
    #expect(project.moments.map(\.frameCount) == [1800, 926])
    #expect(project.segments.map(\.settings) == [SegmentSettings(fullscreen: .a)])
    let plan = RenderPlan(project: project)
    let rendering = try await Rendering.make(media: .init(plan: plan), project: project, store: store)
    #expect(rendering.fullSize == CGSize(width: 3840, height: 2160))
}

/// Set `STAMP_FRAMES` to a folder to save the frames and look at them.
@Test(.enabled(if: FileManager.default.fileExists(atPath: samples.path)))
func sampleStampsAreUnreadable() async throws {
    let root = FootageRoot(name: "Samples", bookmark: Data())
    let store = ClipStore()
    await store.setRoot(root.id, url: samples)
    let found = FootageLibrary.organize(try await FootageScanner.scan(samples, rootID: root.id)).flatMap(\.moments)
    var project = Project()
    project.add(try await store.inspect(found) { _ in }.moments, roots: [root])
    project.split(at: 1800)
    project.update(project.segments[1].id) { $0.showsMini = true }
    let size = CGSize(width: 1920, height: 1080)

    func frame(_ project: Project, second: Double) async throws -> CGImage {
        let plan = RenderPlan(project: project)
        let rendering = try await Rendering.make(media: .init(plan: plan), project: project, store: store)
        let generator = AVAssetImageGenerator(asset: rendering.asset)
        generator.videoComposition = rendering.videoComposition(plan: plan, renderSize: size)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try await generator.image(at: CMTime(seconds: second, preferredTimescale: 600)).image
    }
    /// The largest jump in brightness between neighbouring points along a line. Letters make big ones.
    func contrast(_ image: CGImage, x: ClosedRange<Double>, y: Double) throws -> Int {
        let values = try stride(from: x.lowerBound, to: x.upperBound, by: 2.0 / 1920).map {
            try color(in: image, x: $0, y: y)[1]
        }
        return zip(values, values.dropFirst()).map { abs($0 - $1) }.max() ?? 0
    }

    var blurred = project
    blurred.stampRemoval.method = .blur
    var cropped = project
    cropped.stampRemoval.method = .crop
    for (second, right) in [(15.0, 0.28), (75, 0.56)] {
        let before = try await frame(project, second: second)
        let after = try await frame(blurred, second: second)
        #expect(try contrast(before, x: 0.02...right, y: 0.971) > 60)
        #expect(try contrast(after, x: 0.02...right, y: 0.971) < 12)
        if second == 75 { // B's stamp, in the mini view
            #expect(try contrast(before, x: 0.705...0.78, y: 0.976) > 60)
            #expect(try contrast(after, x: 0.705...0.78, y: 0.976) < 6)
        }
        // The picture outside the blur matches AVFoundation's own compositor.
        for point in stride(from: 0.05, to: 0.95, by: 0.1) {
            let (old, new) = (try color(in: before, x: point, y: 0.12), try color(in: after, x: point, y: 0.12))
            #expect(zip(old, new).allSatisfy { abs($0 - $1) <= 25 }, "\(old) became \(new)")
        }
        // Cropping shows the same picture, enlarged from the middle of the top edge.
        let enlarged = try await frame(cropped, second: second)
        let scale = try #require(RenderPlan(project: cropped).slices[second == 15 ? 0 : 1].crops[second == 15 ? .b : .a]).width
        for point in stride(from: 0.05, to: 0.95, by: 0.1) {
            let old = try color(in: before, x: 0.5 + (point - 0.5) * scale, y: 0.12 * scale)
            let new = try color(in: enlarged, x: point, y: 0.12)
            #expect(zip(old, new).allSatisfy { abs($0 - $1) <= 40 }, "\(old) became \(new)")
        }
        if let folder = ProcessInfo.processInfo.environment["STAMP_FRAMES"] {
            for (name, image) in [("before", before), ("after", after), ("cropped", enlarged)] {
                let url = URL(filePath: folder).appending(path: "\(name)-\(Int(second)).png")
                let file = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
                CGImageDestinationAddImage(file, image, nil)
                #expect(CGImageDestinationFinalize(file))
            }
        }
    }
}

/// The second camera starts 1.5 seconds late at power-on, but its name says 3, as the Miofive S1's do.
@Test func aLateCameraPlaysOnceAndInTime() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    try await fixture.addClip("Normal/121826_122650_261218_082650_01A.MP4", frames: 120, rate: 30, luma: 81, cb: 90, cr: 240)
    try await fixture.addClip("Emr/121826_122653_261218_082653_02B.MP4", frames: 60, rate: 24, luma: 41, cb: 240, cr: 110)
    try await fixture.addClip("Normal/121826_122654_261218_082654_03A.MP4", frames: 60, rate: 30, luma: 81, cb: 90, cr: 240)
    try await fixture.addClip("Normal/121826_122654_261218_082654_04B.MP4", frames: 48, rate: 24, luma: 41, cb: 240, cr: 110)
    var project = try await fixture.importAll()
    #expect(project.moments.map(\.clips.count) == [2, 2])
    #expect(project.moments[0].clips[.b]?.delay == 45)
    #expect(project.frameCount == 180)
    #expect(project.segments.count == 1)
    project.update(project.segments[0].id) { $0.showsMini = true }

    let (rendering, plan) = try await fixture.rendering(project)
    // B begins with its first frame, 1.5 seconds in, and carries straight on into the next clip.
    let tracks = try await rendering.asset.loadTracks(withMediaType: .video)
    var pieces: [[Double]] = []
    for track in tracks where track.trackID == 1 + CMPersistentTrackID(Camera.b.order) * 2 {
        for segment in try await track.load(.segments) where !segment.isEmpty {
            let (source, target) = (segment.timeMapping.source, segment.timeMapping.target)
            pieces.append([source.start.seconds, target.start.seconds, target.duration.seconds])
        }
    }
    #expect(pieces == [[0, 1.5, 2.5], [0, 4, 2]])

    let output = fixture.folder.appending(path: "out.mp4")
    try await VideoExporter.export(rendering, plan: plan, to: output) { _ in }
    let asset = AVURLAsset(url: output)
    #expect(try await asset.load(.duration).seconds == 6)
    let generator = AVAssetImageGenerator(asset: asset)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    for (second, mini) in [(0.5, Camera.a), (1.4, .a), (1.6, .b), (3.9, .b), (4.1, .b), (5.8, .b)] {
        let image = try await generator.image(at: CMTime(seconds: second, preferredTimescale: 600)).image
        #expect(try camera(in: image, x: 0.5, y: 0.5) == .a)
        #expect(try camera(in: image, x: 0.85, y: 0.85) == mini, "at \(second)")
    }
}

/// Needs real footage, because it has sound. Stopping the picture used to leave the sound waiting for it forever.
@Test(.enabled(if: FileManager.default.fileExists(atPath: samples.path)))
func exportStopsPartWay() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let root = FootageRoot(name: "Samples", bookmark: Data())
    let found = FootageLibrary.organize(try await FootageScanner.scan(samples, rootID: root.id)).flatMap(\.moments)
    let store = ClipStore()
    await store.setRoot(root.id, url: samples)
    var project = Project()
    project.add(try await store.inspect(found) { _ in }.moments, roots: [root])
    let plan = RenderPlan(project: project)
    let rendering = try await Rendering.make(media: .init(plan: plan), project: project, store: store)

    // It only sometimes got stuck, so once isn't enough.
    for point in [0.02, 0.03, 0.04, 0.05] {
        let output = fixture.folder.appending(path: "out.mp4")
        let (progress, report) = AsyncStream.makeStream(of: Double.self)
        let (ended, end) = AsyncStream.makeStream(of: Bool.self)
        let export = Task {
            do { try await VideoExporter.export(rendering, plan: plan, to: output) { report.yield($0) } } catch { end.yield(true) }
            report.finish()
        }
        for await done in progress where done > point { break }
        export.cancel()
        let limit = Task { try await Task.sleep(for: .seconds(10)); end.yield(false) }
        var stopped = ended.makeAsyncIterator()
        #expect(await stopped.next() == true)
        limit.cancel()
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }
}
