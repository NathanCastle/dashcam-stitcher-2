import Foundation
import Testing
@testable import DashcamCore

private let root = FootageRoot(name: "Card", bookmark: Data())
private let epoch = Date(timeIntervalSince1970: 1_797_609_461)

private func moment(at seconds: Double, a: Int?, b: Int?, audio: Set<Camera> = [.a, .b]) -> Moment {
    var clips: [Camera: Clip] = [:]
    for (camera, frames) in [(Camera.a, a), (.b, b)] {
        guard let frames else { continue }
        clips[camera] = Clip(
            location: ClipLocation(rootID: root.id, path: "\(seconds)\(camera)"),
            frameCount: frames, hasAudio: audio.contains(camera))
    }
    return Moment(start: epoch.addingTimeInterval(seconds), utcOffset: -14400, clips: clips)
}

private func project(_ moments: Moment...) -> Project {
    var project = Project()
    project.add(moments, roots: [root])
    return project
}

@Test func roundedDurationsGiveWholeFrames() {
    #expect(Frames.count(seconds: 30.866667) == 926)
    #expect(Frames.count(seconds: 926.0 / 30) == 926)
    #expect(Frames.count(seconds: 722.0 / 24) == 902)
}

@Test func eachDriveBecomesOneSegment() {
    let project = project(
        moment(at: 0, a: 1800, b: 1800), moment(at: 60, a: 1800, b: 1800), moment(at: 600, a: 900, b: nil))
    #expect(project.segments.map(\.frameCount) == [3600, 900])
    #expect(project.segments.map(\.sourceStart) == [0, 3600])
}

@Test func addedFootageKeepsEditsAndGoesInRecordingOrder() {
    var project = project(moment(at: 600, a: 1800, b: 1800))
    project.split(at: 300)
    project.update(project.segments[1].id) { $0.fullscreen = .b }
    let before = project.segments
    project.add([moment(at: 0, a: 900, b: 900), moment(at: 600, a: 1800, b: 1800)], roots: [root])
    #expect(Array(project.segments.dropFirst()) == before)
    #expect(project.segments[0].sourceStart == 1800)
    #expect(project.moments.count == 2)
    #expect(project.roots.count == 1)
}

@Test func splitKeepsFootageAndSettings() {
    var project = project(moment(at: 0, a: 1800, b: 1800))
    project.update(project.segments[0].id) { $0.showsMini = true }
    #expect(!project.canSplit(at: 0))
    #expect(!project.canSplit(at: 1800))
    let second = project.split(at: 700)
    #expect(project.segments.map(\.frameCount) == [700, 1100])
    #expect(project.segments[1].id == second)
    #expect(project.segments[1].sourceStart == 700)
    #expect(project.segments[1].settings.showsMini)
    #expect(!project.canSplit(at: 700))
}

@Test func duplicateRepeatsFootageWithIndependentSettings() throws {
    var project = project(moment(at: 0, a: 1800, b: 1800))
    let original = project.segments[0].id
    let duplicated = project.duplicate(original)
    let copy = try #require(duplicated)
    project.update(copy) { $0.fullscreen = .b; $0.showsMini = true }
    #expect(project.segments[0].settings.fullscreen == .a)

    let plan = RenderPlan(project: project)
    #expect(plan.frameCount == 3600)
    #expect(plan.slices.map(\.sourceOffset) == [0, 0])
    #expect(plan.slices.map(\.fullscreen) == [.a, .b])
    #expect(plan.slices.map { $0.mini != nil } == [false, true])

    project.remove(original)
    #expect(project.segments.map(\.id) == [copy])
}

@Test func planFillsInForAMissingCamera() {
    var project = project(moment(at: 0, a: nil, b: 1800, audio: [.b]), moment(at: 60, a: 926, b: 902))
    project.update(project.segments[0].id) { $0.showsMini = true }
    let slices = RenderPlan(project: project).slices
    #expect(slices.map(\.frameCount) == [1800, 902, 24])
    #expect(slices.map(\.fullscreen) == [.b, .a, .a])
    #expect(slices.map { $0.mini != nil } == [false, true, false])
    #expect(slices.map(\.audio) == [.b, .a, .a])
    #expect(slices.map(\.outputStart) == [0, 1800, 2702])
}

@Test func hiddenSegmentsAreSkipped() {
    var project = project(moment(at: 0, a: 900, b: 900))
    project.split(at: 300)
    project.split(at: 600)
    project.update(project.segments[1].id) { $0.isHidden = true }
    let plan = RenderPlan(project: project)
    #expect(project.frameCount == 900)
    #expect(plan.frameCount == 600)
    #expect(project.visibleFrameCount == 600)
    #expect(plan.outputFrame(timelineFrame: 299) == 299)
    #expect(plan.outputFrame(timelineFrame: 450) == 300)
    #expect(plan.outputFrame(timelineFrame: 650) == 350)
    #expect(plan.timelineFrame(outputFrame: 299) == 299)
    #expect(plan.timelineFrame(outputFrame: 300) == 600)
    #expect(plan.timelineFrame(outputFrame: 600) == 900)
}

@Test func mutedSegmentIsSilent() {
    var project = project(moment(at: 0, a: 900, b: 900))
    project.update(project.segments[0].id) { $0.audio = .muted }
    #expect(RenderPlan(project: project).slices[0].audio == nil)
}

@Test func clockShowsCameraLocalTime() {
    var project = project(moment(at: 0, a: 1800, b: 1800))
    project.duplicate(project.segments[0].id)
    #expect(project.cameraClock(at: 300) == epoch.addingTimeInterval(-14400 + 10))
    #expect(project.cameraClock(at: 2100) == epoch.addingTimeInterval(-14400 + 10))
}

@Test func miniStaysInFrameAndSnapsToCorners() {
    let far = MiniFrame(x: 9, y: -9, scale: 9)
    #expect(far.scale == 0.5)
    #expect(far.x == 1 - 0.5 - MiniFrame.margin)
    #expect(far.y == MiniFrame.margin)
    #expect(MiniFrame(x: 0.03, y: 0.03, scale: 0.29).snappedToCorner() == MiniFrame(x: 0, y: 0, scale: 0.29))
    let edge = MiniFrame(x: 0.03, y: 0.35, scale: 0.29)
    #expect(edge.snappedToCorner() == edge)
}

@Test func projectSurvivesSaving() throws {
    var project = project(moment(at: 0, a: 1800, b: 900))
    project.split(at: 100)
    let data = try JSONEncoder().encode(project)
    #expect(try JSONDecoder().decode(Project.self, from: data) == project)
}

@Test func newFootageStartsWithACameraItHas() {
    let clip = Clip(location: ClipLocation(rootID: root.id, path: "x"), frameCount: 900, hasAudio: true)
    let project = project(Moment(start: epoch, utcOffset: 0, clips: [.rear: clip, .front: clip]))
    #expect(project.cameras == [.front, .rear])
    #expect(project.segments[0].settings.fullscreen == .front)
    #expect(project.segments[0].settings.audio == .camera(.front))
}

@Test func thirdCameraCanBeTheMiniView() {
    let clip = { (frames: Int) in
        Clip(location: ClipLocation(rootID: root.id, path: "x"), frameCount: frames, hasAudio: false)
    }
    var project = project(
        Moment(start: epoch, utcOffset: 0, clips: [.front: clip(900), .rear: clip(900), .interior: clip(600)]))
    project.update(project.segments[0].id) { $0.showsMini = true }
    #expect(RenderPlan(project: project).slices.map(\.miniCamera) == [.rear, .rear])
    project.update(project.segments[0].id) { $0.miniCamera = .interior }
    #expect(RenderPlan(project: project).slices.map(\.miniCamera) == [.interior, nil])
    project.update(project.segments[0].id) { $0.fullscreen = .interior }
    #expect(RenderPlan(project: project).slices.map(\.fullscreen) == [.interior, .front])
}

/// An edit saved before there were more than two cameras.
@Test func olderEditsStillOpen() throws {
    let saved = """
        {"fullscreen":"B","showsMini":true,"mini":{"x":0.7,"y":0.7,"scale":0.29},"audio":"cameraB","isHidden":false}
        """
    let settings = try JSONDecoder().decode(SegmentSettings.self, from: Data(saved.utf8))
    #expect(settings.fullscreen == .b)
    #expect(settings.audio == .camera(.b))
    #expect(settings.miniCamera(from: [.a, .b]) == .a)
}

@Test func mergingUndoesASplit() {
    var project = project(moment(at: 0, a: 1800, b: 1800))
    let original = project.segments[0]
    #expect(!project.canMerge(near: 700))
    project.split(at: 700)
    // The playhead is still at the split, which is in the second part.
    project.merge(near: 700)
    #expect(project.segments.count == 1)
    #expect(project.segments[0].sourceStart == original.sourceStart)
    #expect(project.segments[0].frameCount == original.frameCount)
    #expect(project.segments[0].settings == original.settings)
}

@Test func mergingUsesTheNearestSplitAndTheCurrentSettings() {
    var project = project(moment(at: 0, a: 1800, b: 1800))
    project.split(at: 600)
    project.split(at: 1200)
    let middle = project.segments[1].id
    project.update(middle) { $0.fullscreen = .b }
    var late = project
    late.merge(near: 1100)
    #expect(late.segments.map(\.frameCount) == [600, 1200])
    #expect(late.segments[1].id == middle && late.segments[1].settings.fullscreen == .b)
    project.merge(near: 700)
    #expect(project.segments.map(\.frameCount) == [1200, 600])
    #expect(project.segments[0].id == middle && project.segments[0].settings.fullscreen == .b)
    // The start is nearer, but has nothing to merge with.
    project.merge(near: 10)
    #expect(project.segments.map(\.frameCount) == [1800])
}

@Test func onlyFootageThatCarriesOnCanMerge() {
    // One drive over two clips, then another drive.
    var project = project(
        moment(at: 0, a: 1800, b: 1800), moment(at: 60, a: 1800, b: 1800), moment(at: 600, a: 900, b: 900))
    #expect(!project.canMerge(near: 3600))
    project.split(at: 1800) // Exactly between the clips
    #expect(project.canMerge(near: 1800))
    let first = project.segments[0].id
    project.remove(project.segments[1].id)
    #expect(!project.canMerge(near: 1800))
    project.duplicate(first)
    #expect(!project.canMerge(near: 1800))
}

@Test func mergingKeepsAnnotationsFromBothParts() {
    var project = project(moment(at: 0, a: 1800, b: 1800))
    let region = Region(x: 0.1, y: 0.1, width: 0.2, height: 0.2)
    let shared = Annotation(kind: .block, region: region), moved = Annotation(kind: .blur, region: region)
    project.update(project.segments[0].id) { $0.annotations = [shared, moved] }
    project.split(at: 900)
    let extra = Annotation(kind: .text("Hi"), region: region)
    project.update(project.segments[0].id) { $0.annotations.append(extra) }
    project.update(project.segments[1].id) { $0.annotations[1].region = region.moved(x: 0.3, y: 0) }
    project.merge(near: 900)
    let kept = project.segments[0].settings.annotations
    #expect(kept.map(\.kind) == [.block, .blur, .blur, .text("Hi")])
    #expect(kept[1].region != kept[2].region && kept[2].region == region)
    #expect(Set(kept.map(\.id)).count == 4)
}
