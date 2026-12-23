import AVFoundation
import DashcamCore
import Metal
import QuartzCore
import Testing
@testable import DashcamMedia

/// Stills and exports don't show how a player treats colour, so this draws the player's own layer.
@MainActor
private func playerColor(_ rendering: Rendering, _ plan: RenderPlan, second: Double) async throws -> [Int] {
    let size = 64
    let item = AVPlayerItem(asset: rendering.asset)
    item.videoComposition = rendering.videoComposition(plan: plan, renderSize: CGSize(width: 640, height: 360))
    let player = AVPlayer(playerItem: item)
    let layer = AVPlayerLayer(player: player)
    layer.videoGravity = .resize
    layer.frame = CGRect(x: 0, y: 0, width: size, height: size)
    let deadline = ContinuousClock.now + .seconds(10)
    while item.status != .readyToPlay, .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    await player.seek(to: CMTime(seconds: second, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)

    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm, width: size, height: size, mipmapped: false)
    descriptor.usage = [.renderTarget, .shaderRead]
    descriptor.storageMode = .shared
    let device = try #require(MTLCreateSystemDefaultDevice())
    let texture = try #require(device.makeTexture(descriptor: descriptor))
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let renderer = CARenderer(mtlTexture: texture, options: [kCARendererColorSpace: space])
    renderer.layer = layer
    renderer.bounds = layer.bounds
    // Drawn until a picture arrives and stays the same.
    var last = [0, 0, 0], steady = 0
    while steady < 10, .now < deadline {
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        try await Task.sleep(for: .milliseconds(25))
        var pixel = [UInt8](repeating: 0, count: 4)
        texture.getBytes(&pixel, bytesPerRow: 4, from: MTLRegionMake2D(size / 2, size / 2, 1, 1), mipmapLevel: 0)
        let color = [Int(pixel[2]), Int(pixel[1]), Int(pixel[0])]
        steady = color == last && color.reduce(0, +) > 30 ? steady + 1 : 0
        last = color
    }
    return last
}

@Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
func effectsDontChangeThePlayersColors() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    // A mid grey, where different brightness curves disagree the most.
    try await fixture.addClip("121826_155740_261218_115740_02A.MP4", frames: 60, rate: 30, luma: 110, cb: 128, cr: 128)
    var project = try await fixture.importAll()
    let (plain, plainPlan) = try await fixture.rendering(project)
    let expected = try await playerColor(plain, plainPlan, second: 1)
    #expect(expected.allSatisfy { $0 > 60 }, "\(expected)")
    for method in [StampRemoval.Method.blur, .crop] {
        project.stampRemoval.method = method
        let (rendering, plan) = try await fixture.rendering(project)
        let color = try await playerColor(rendering, plan, second: 1)
        #expect(zip(color, expected).allSatisfy { abs($0 - $1) <= 2 }, "\(method): \(color), not \(expected)")
    }
}
