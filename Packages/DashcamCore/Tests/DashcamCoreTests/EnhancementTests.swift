import Foundation
import Testing
@testable import DashcamCore

/// Measured on real daytime footage, which looks hazy.
private let day = ColorLevels(black: 0.16, middle: 0.47, white: 0.98)
private let night = ColorLevels(black: 0.02, middle: 0.08, white: 0.7)

@Test func noStrengthChangesNothing() {
    for levels in [day, night] {
        let grade = ColorGrade(levels: levels, strength: 0)
        for color in [SIMD3(0.1, 0.5, 0.9), SIMD3(0, 0, 0), SIMD3(1, 1, 1), SIMD3(0.3, 0.3, 0.2)] {
            #expect((grade.apply(to: color) - color).max() < 1e-9 && (color - grade.apply(to: color)).max() < 1e-9)
        }
    }
}

@Test func enhancingDeepensBlacksAndKeepsTheOverallBrightness() {
    let grade = ColorGrade(levels: day, strength: 0.6)
    #expect(grade.tone(0.16) < 0.1)
    #expect(abs(grade.tone(0.47) - 0.47) < 0.04)
    #expect(grade.tone(0.8) > 0.8)
}

@Test(arguments: [day, night, ColorLevels(black: 0, middle: 0, white: 0), ColorLevels(black: 1, middle: 1, white: 1)])
func brighterStaysBrighter(levels: ColorLevels) {
    let grade = ColorGrade(levels: levels, strength: 1)
    let tones = (0...100).map { grade.tone(Double($0) / 100) }
    #expect(zip(tones, tones.dropFirst()).allSatisfy { $0 <= $1 })
    #expect(tones.allSatisfy { (0...1).contains($0) })
    #expect(grade.cube(size: 9).allSatisfy { (-0.0001...1.0001).contains($0) })
}

@Test func dullColoursGainMoreThanVividOnesAndGreysStayGrey() {
    let grade = ColorGrade(levels: day, strength: 1)
    func gain(_ color: SIMD3<Double>) -> Double {
        let result = grade.colored(color)
        return (result.max() - result.min()) / (color.max() - color.min())
    }
    #expect(gain(SIMD3(0.4, 0.45, 0.55)) > 1.3)
    #expect(gain(SIMD3(0.1, 0.3, 0.8)) < 1.2)
    #expect(gain(SIMD3(0.5, 0.505, 0.51)) < 1.02)
    let grey = grade.apply(to: SIMD3(repeating: 0.4))
    #expect(grey.max() - grey.min() < 1e-9)
}

@Test func nightIsEnhancedGently() {
    let byDay = ColorGrade(levels: day, strength: 1), byNight = ColorGrade(levels: night, strength: 1)
    // A shape in the dark is still there.
    #expect(byNight.tone(0.05) > 0.025)
    #expect(byDay.tone(0.05) < 0.001)
}

@Test func levelsComeFromTheHistogram() throws {
    var histogram = [Int](repeating: 0, count: 256)
    histogram[51] = 40
    histogram[102] = 30
    histogram[204] = 30
    #expect(ColorLevels(histogram: histogram) == ColorLevels(black: 0.2, middle: 0.4, white: 0.8))
    #expect(ColorLevels(histogram: [Int](repeating: 0, count: 256)) == nil)
}

@Test func enhancementReachesThePlanAndSurvivesSaving() throws {
    let root = FootageRoot(name: "Card", bookmark: Data())
    let start = Date(timeIntervalSince1970: 1_797_609_461)
    func moment(_ seconds: Double) -> Moment {
        let location = ClipLocation(rootID: root.id, path: "\(seconds)")
        return Moment(start: start.addingTimeInterval(seconds), utcOffset: 0, clips: [.a: Clip(location: location, frameCount: 300, hasAudio: true)])
    }
    var project = Project()
    // The second batch comes before the first, and carries straight on into it.
    project.add([moment(10), moment(5000)], roots: [root])
    project.add([moment(0)], roots: [root])
    #expect(project.drives == [[2, 0], [1]])

    #expect(RenderPlan(project: project).slices.allSatisfy { $0.enhancement == 0 })
    var saved = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
    saved["enhancement"] = nil
    #expect(try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: saved)) == project)

    project.enhancement.isOn = true
    project.enhancement.strength = 0.4
    #expect(RenderPlan(project: project).slices.allSatisfy { $0.enhancement == 0.4 })
    #expect(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)) == project)
}

@Test func theTableMatchesTheGrade() {
    let grade = ColorGrade(levels: ColorLevels(black: 0.05, middle: 0.4, white: 0.9), strength: 0.8)
    let size = 9
    let cube = grade.cube(size: size)
    #expect(cube.count == size * size * size * 4)
    for index in 0..<(size * size * size) {
        let place = SIMD3(Double(index % size), Double(index / size % size), Double(index / size / size))
        let color = grade.apply(to: place / Double(size - 1))
        for channel in 0..<3 { #expect(abs(Double(cube[index * 4 + channel]) - color[channel]) < 1e-6) }
        #expect(cube[index * 4 + 3] == 1)
    }
}
