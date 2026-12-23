import CoreGraphics
import Foundation
import Testing
@testable import DashcamCore

/// Where a straightened point came from.
private func original(_ point: CGPoint, _ lens: Lens) -> CGPoint {
    let distance = hypot(point.x, point.y)
    guard distance > 0 else { return point }
    let scale = atan(distance * lens.halfAngle) / lens.halfAngle / distance
    return CGPoint(x: point.x * scale, y: point.y * scale)
}

@Test(arguments: [
    CGRect(x: -1, y: -0.5625, width: 2, height: 1.125), // The whole picture
    CGRect(x: -0.861, y: -0.5625, width: 1.722, height: 0.9686), // Without a stamp at the bottom
    CGRect(x: 0.1, y: -0.4, width: 0.8, height: 0.45), // Beside the middle
    CGRect(x: -0.5, y: -0.5625, width: 1, height: 0.45), // Above the middle
], [20.0, 97, 122])
func straighteningOnlyShowsWhatWasInside(area: CGRect, degrees: Double) throws {
    let lens = Lens(degreesAcross: degrees)
    let window = try #require(lens.largestWindow(in: area))
    #expect(abs(window.width / window.height - area.width / area.height) < 1e-9)
    let allowed = area.insetBy(dx: -1e-9, dy: -1e-9)
    for step in stride(from: 0.0, through: 1, by: 0.02) {
        for point in [
            CGPoint(x: window.minX + step * window.width, y: window.minY),
            CGPoint(x: window.minX + step * window.width, y: window.maxY),
            CGPoint(x: window.minX, y: window.minY + step * window.height),
            CGPoint(x: window.maxX, y: window.minY + step * window.height),
        ] {
            let source = original(point, lens)
            #expect(allowed.contains(source))
            let back = lens.straightened(source)
            #expect(hypot(back.x - point.x, back.y - point.y) < 1e-9)
        }
    }
}

@Test func onlyKnownLensesAreStraightened() {
    let miofive = "121826_155741_261218_115741_013812A.MP4"
    #expect(Lens.known(for: .a, filename: miofive) == Lens(degreesAcross: 122))
    #expect(Lens.known(for: .b, filename: miofive) == Lens(degreesAcross: 97))
    #expect(Lens.known(for: .front, filename: "20230115_143022_F.MP4") == nil)
    #expect(Lens(degreesAcross: 122).scaled(by: 0) == nil)
}

@Test func straighteningReachesThePlanAndSurvivesSaving() throws {
    var project = Project()
    let location = ClipLocation(rootID: UUID(), path: "121826_155741_261218_115741_013812A.MP4")
    project.add(
        [Moment(start: Date(timeIntervalSince1970: 0), utcOffset: 0, clips: [.a: Clip(location: location, frameCount: 60, hasAudio: false)])],
        roots: [])
    #expect(project.canStraighten)
    #expect(RenderPlan(project: project).slices[0].lenses.isEmpty)
    var saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
    saved["straightening"] = nil
    #expect(try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: saved)) == project)

    project.straightening.isOn = true
    project.straightening.strength = 0.5
    let half = try #require(RenderPlan(project: project).slices[0].lenses[.a])
    #expect(abs(half.halfAngle - Lens(degreesAcross: 61).halfAngle) < 1e-9)
    #expect(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)) == project)
}
