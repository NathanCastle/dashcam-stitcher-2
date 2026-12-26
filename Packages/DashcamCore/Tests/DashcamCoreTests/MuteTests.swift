import Foundation
import Testing
@testable import DashcamCore

private let root = FootageRoot(name: "Card", bookmark: Data())
private let location = ClipLocation(rootID: root.id, path: "1A")

/// Twenty seconds from two cameras, with lines at 2–4, 4–6 and 10–12 seconds.
private func project() -> Project {
    var project = Project()
    let other = ClipLocation(rootID: root.id, path: "1B")
    project.add([Moment(start: Date(timeIntervalSince1970: 1_797_609_461), utcOffset: 0, clips: [
        .a: Clip(location: location, frameCount: 600, hasAudio: true),
        .b: Clip(location: other, frameCount: 600, hasAudio: true),
    ])], roots: [root])
    return project
}

private func lines(_ project: Project) -> [TranscriptEntry] {
    project.transcript(from: [location: [
        SpokenLine(start: 2, end: 4, text: "one"), SpokenLine(start: 4, end: 6, text: "two"),
        SpokenLine(start: 10, end: 12, text: "three"),
    ]])
}

private func shape(_ project: Project) -> [String] {
    project.segments.map { "\($0.sourceStart)+\($0.frameCount) \($0.settings.audio.camera?.rawValue ?? "muted")" }
}

@Test func mutingALineCutsItOut() {
    var project = project()
    let before = lines(project)
    project.toggleSound(of: before[0])
    #expect(shape(project) == ["0+60 A", "60+60 muted", "120+480 A"])
    let after = lines(project)
    #expect(after.map(\.isMuted) == [true, false, false])
    // The list doesn't jump about, because every line is still the same line.
    #expect(after.map(\.id) == before.map(\.id))
    #expect(RenderPlan(project: project).slices.map(\.audio) == [.a, nil, .a])
}

@Test func unmutingALineJoinsItUpAgain() {
    var project = project()
    let original = project
    project.toggleSound(of: lines(project)[0])
    project.toggleSound(of: lines(project)[0])
    #expect(project == original)
}

@Test func unmutingKeepsTheSoundAround() {
    var project = project()
    project.update(project.segments[0].id) { $0.audio = .camera(.b) }
    let original = project
    project.toggleSound(of: lines(project)[2])
    project.toggleSound(of: lines(project)[2])
    #expect(project == original)
}

@Test func neighbouringLinesMuteSeparately() {
    var project = project()
    let original = project
    project.toggleSound(of: lines(project)[0])
    project.toggleSound(of: lines(project)[1])
    #expect(shape(project) == ["0+60 A", "60+60 muted", "120+60 muted", "180+420 A"])
    project.toggleSound(of: lines(project)[0])
    #expect(shape(project) == ["0+120 A", "120+60 muted", "180+420 A"])
    project.toggleSound(of: lines(project)[1])
    #expect(project == original)
}

@Test func unmutingOnlyJoinsMatchingPieces() {
    var project = project()
    project.toggleSound(of: lines(project)[0])
    // Something else about the muted piece changes, so it can't be put back.
    project.update(project.segments[1].id) { $0.showsMini = true }
    project.toggleSound(of: lines(project)[0])
    #expect(shape(project) == ["0+60 A", "60+60 A", "120+480 A"])

    // One side matches and the other doesn't.
    project.toggleSound(of: lines(project)[0])
    project.update(project.segments[0].id) { $0.showsMini = true }
    project.toggleSound(of: lines(project)[0])
    #expect(shape(project) == ["0+120 A", "120+480 A"])
}

@Test func unmutingNeverReplacesAnotherPiecesSound() {
    var project = project()
    project.toggleSound(of: lines(project)[0])
    project.update(project.segments[2].id) { $0.audio = .camera(.b) }
    project.toggleSound(of: lines(project)[0])
    #expect(shape(project) == ["0+120 A", "120+480 B"])
}

@Test func oneLineOfAMutedSegmentCanBeHeard() {
    var project = project()
    project.toggleSound(of: project.segments[0].id)
    #expect(shape(project) == ["0+600 muted"])
    project.toggleSound(of: lines(project)[2])
    #expect(shape(project) == ["0+300 muted", "300+60 A", "360+240 muted"])
}

@Test func mutingLeavesNoSlivers() {
    var project = project()
    // Three frames before the first line, and two after the second.
    project.split(at: 57)
    project.split(at: 122)
    project.toggleSound(of: lines(project)[0])
    #expect(shape(project) == ["0+57 A", "57+65 muted", "122+478 A"])
}

@Test func repeatedFootageMutesOnce() {
    var project = project()
    project.duplicate(project.segments[0].id)
    let copies = lines(project)
    #expect(Set(copies.map(\.id)).count == 6)
    project.toggleSound(of: copies[3])
    #expect(lines(project).map(\.isMuted) == [false, false, false, true, false, false])
}

@Test func segmentsGetTheirUsualSoundBack() {
    var project = project()
    let id = project.segments[0].id
    project.update(id) { $0.fullscreen = .b; $0.audio = .camera(.b) }
    project.toggleSound(of: id)
    project.toggleSound(of: id)
    #expect(project.segments[0].settings.audio == .camera(.a))
}

@Test func noiseReductionReachesThePlanAndSurvivesSaving() throws {
    var project = project()
    var saved = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
    saved["noiseReduction"] = nil
    #expect(try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: saved)) == project)
    #expect(RenderPlan(project: project).slices.allSatisfy { !$0.reducesNoise })
    project.noiseReduction.isOn = true
    #expect(RenderPlan(project: project).slices.allSatisfy { $0.reducesNoise })
    #expect(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)) == project)
}
