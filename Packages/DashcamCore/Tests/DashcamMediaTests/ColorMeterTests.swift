import AVFoundation
import DashcamCore
import Testing
@testable import DashcamMedia

@Test func enhancingUsesEachCamerasOwnLevels() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    // Dark grey and light grey, as video-range brightness.
    try await fixture.addClip("121826_155740_261218_115740_02A.MP4", frames: 60, rate: 30, luma: 60, cb: 128, cr: 128)
    try await fixture.addClip("121826_155740_261218_115740_03B.MP4", frames: 60, rate: 30, luma: 180, cb: 128, cr: 128)
    var project = try await fixture.importAll()
    let levels = await ColorMeter(store: fixture.store).levels(for: project)
    let a = try #require(levels[0]?[.a]), b = try #require(levels[0]?[.b])
    #expect(abs(a.middle - (60 - 16) / 219.0) < 0.02, "\(a)")
    #expect(abs(b.middle - (180 - 16) / 219.0) < 0.02, "\(b)")

    project.enhancement.isOn = true
    project.enhancement.strength = 1
    project.update(project.segments[0].id) { $0.showsMini = true }
    var (rendering, plan) = try await fixture.rendering(project)
    func greys() async throws -> [Double] {
        let generator = AVAssetImageGenerator(asset: rendering.asset)
        generator.videoComposition = rendering.videoComposition(plan: plan, renderSize: CGSize(width: 640, height: 360))
        let image = try await generator.image(at: CMTime(value: 1, timescale: 1)).image
        return try [(0.2, 0.2), (0.85, 0.85)].map { Double(try color(in: image, x: $0.0, y: $0.1)[1]) / 255 }
    }
    // Without levels there's nothing to go on, so the picture stays as it is.
    let before = try await greys()
    rendering.levels = levels
    let after = try await greys()
    #expect(before != after)
    for (index, (levels, old)) in zip([a, b], before).enumerated() {
        #expect(abs(after[index] - ColorGrade(levels: levels, strength: 1).apply(to: SIMD3(repeating: old)).x) < 0.03, "\(old) became \(after[index])")
    }
}
