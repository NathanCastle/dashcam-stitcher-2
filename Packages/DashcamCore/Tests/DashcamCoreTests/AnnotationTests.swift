import Foundation
import Testing
@testable import DashcamCore

private let root = FootageRoot(name: "Card", bookmark: Data())

private func project(cameras: [Camera], name: (Camera) -> String) -> Project {
    let clips = cameras.map { camera in
        (camera, Clip(location: ClipLocation(rootID: root.id, path: "DCIM/" + name(camera)), frameCount: 900, hasAudio: true))
    }
    var project = Project()
    project.add([Moment(start: .now, utcOffset: 0, clips: Dictionary(uniqueKeysWithValues: clips))], roots: [root])
    return project
}

private func miofive() -> Project {
    project(cameras: [.a, .b]) { "121826_155741_261218_115741_01381\($0 == .a ? "2A" : "3B").MP4" }
}

@Test func regionsStayInsideThePicture() {
    let region = Region(x: 0.9, y: -1, width: 0.5, height: 0)
    #expect(region == Region(x: 0.5, y: 0, width: 0.5, height: Region.minimumSize))
    let middle = Region(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
    #expect(middle.moved(x: 1, y: -1) == Region(x: 0.5, y: 0, width: 0.5, height: 0.5))
    #expect(middle.resized(left: false, top: true, x: 1, y: -1) == Region(x: 0.25, y: 0, width: 0.75, height: 0.75))
    // Dragging a corner past the opposite one stops at the smallest size, without moving that corner.
    let small = middle.resized(left: true, top: false, x: 1, y: -1)
    #expect(abs(small.x + small.width - 0.75) < 1e-9)
    #expect(small.y == 0.25)
    #expect(abs(small.width - Region.minimumSize) < 1e-9)
}

@Test func stampBlurCoversEveryPictureThatShows() {
    var project = miofive()
    #expect(RenderPlan(project: project).slices[0].stampBlurs.isEmpty)
    project.stampRemoval.method = .blur
    #expect(Set(RenderPlan(project: project).slices[0].stampBlurs.keys) == [.a])
    project.split(at: 300)
    project.update(project.segments[1].id) { $0.showsMini = true }
    let slices = RenderPlan(project: project).slices
    #expect(slices.allSatisfy { !$0.stampBlurs.isEmpty })
    #expect(Set(slices[1].stampBlurs.keys) == [.a, .b])
}

@Test func stampBlurStartsWhereTheStampIsAndKeepsAdjustments() throws {
    var project = miofive()
    project.stampRemoval.method = .blur
    let moment = project.moments[0]
    // Where the logo and text were measured in 4K footage, as left, top, right and bottom.
    for (camera, stamp) in [(Camera.a, (56.0, 1880.0, 2190.0, 2138.0)), (.b, (34, 1918, 1106, 2138))] {
        let region = try #require(project.stampRegion(for: camera, in: moment))
        #expect(region.x < stamp.0 / 3840 && region.y < stamp.1 / 2160)
        #expect(region.x + region.width > stamp.2 / 3840 && region.y + region.height > stamp.3 / 2160)
    }
    let moved = Region(x: 0.1, y: 0.1, width: 0.2, height: 0.2)
    project.stampRemoval.adjusted[.a] = moved
    #expect(RenderPlan(project: project).slices[0].stampBlurs == [.a: moved])

    let other = StampRemoval().region(for: .front, filename: "20230115_143022_F.MP4")
    #expect(other.width == 1 && abs(other.y + other.height - 1) < 1e-9)
}

@Test func annotationsBelongToTheirSegmentAndSurviveSaving() throws {
    var project = miofive()
    let region = Region(x: 0.1, y: 0.1, width: 0.2, height: 0.2)
    project.update(project.segments[0].id) {
        $0.annotations = [.init(kind: .text("Hi"), region: region), .init(kind: .blur, region: region)]
    }
    project.split(at: 300)
    project.update(project.segments[1].id) { $0.annotations.removeLast() }
    #expect(RenderPlan(project: project).slices.map(\.annotations.count) == [2, 1])
    project.stampRemoval.method = .blur
    project.stampRemoval.adjusted[.b] = region
    #expect(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)) == project)
}

/// An edit saved before there were annotations.
@Test func editsWithoutAnnotationsStillOpen() throws {
    let project = miofive()
    var saved = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
    saved["stampBlur"] = nil
    var segments = try #require(saved["segments"] as? [[String: Any]])
    var settings = try #require(segments[0]["settings"] as? [String: Any])
    settings["annotations"] = nil
    segments[0]["settings"] = settings
    saved["segments"] = segments
    #expect(try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: saved)) == project)
}

@Test func croppingLeavesTheStampOutOfEveryPicture() throws {
    var project = miofive()
    project.stampRemoval.method = .crop
    project.update(project.segments[0].id) { $0.showsMini = true }
    let slice = RenderPlan(project: project).slices[0]
    #expect(slice.stampBlurs.isEmpty)
    #expect(Set(slice.crops.keys) == [.a, .b])
    for (camera, crop) in slice.crops {
        let stamp = try #require(project.stampRegion(for: camera, in: project.moments[0]))
        #expect(crop.y == 0 && crop.y + crop.height <= stamp.y + 1e-9)
        // The same shape, and most of the picture.
        #expect(abs(crop.width - crop.height) < 1e-9 && crop.width > 0.85)
    }
}

@Test func cropsKeepTheLargestSide() {
    func crop(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Region {
        Region(x: x, y: y, width: width, height: height).largestCropAvoiding
    }
    #expect(crop(0, 0, 1, 0.25) == Region(x: 0.125, y: 0.25, width: 0.75, height: 0.75))
    #expect(crop(0, 0, 0.25, 1) == Region(x: 0.25, y: 0.125, width: 0.75, height: 0.75))
    #expect(crop(0.75, 0, 0.25, 1) == Region(x: 0, y: 0.125, width: 0.75, height: 0.75))
}

/// Edits saved when the stamp could only be blurred.
@Test(arguments: [true, false]) func editsWithTheOldStampBlurStillOpen(isOn: Bool) throws {
    var project = miofive()
    project.stampRemoval.method = isOn ? .blur : .off
    project.stampRemoval.adjusted[.b] = Region(x: 0.1, y: 0.1, width: 0.2, height: 0.2)
    var saved = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
    var stamp = try #require(saved["stampBlur"] as? [String: Any])
    stamp["method"] = nil
    stamp["isOn"] = isOn
    saved["stampBlur"] = stamp
    #expect(try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: saved)) == project)
}

@Test func settingsApplyOnlyToLaterSegments() {
    var project = miofive()
    for frame in [200, 400, 600] { project.split(at: frame) }
    let blur = Annotation(kind: .blur, region: Region(x: 0.1, y: 0.1, width: 0.2, height: 0.2))
    project.update(project.segments[1].id) {
        $0.fullscreen = .b
        $0.showsMini = true
        $0.mini = MiniFrame(x: 0, y: 0, scale: 0.2)
        $0.audio = .muted
        $0.annotations = [Annotation(kind: .text("Only here"), region: blur.region)]
    }
    project.update(project.segments[2].id) { $0.annotations = [blur] }
    project.update(project.segments[3].id) { $0.isHidden = true }
    let first = project.segments[0], source = project.segments[1].settings

    #expect(project.applySettingsToLaterSegments(from: project.segments[1].id) == 2)
    #expect(project.segments[0] == first && project.segments[1].settings == source)
    for segment in project.segments[2...] {
        #expect(segment.settings.fullscreen == .b && segment.settings.showsMini)
        #expect(segment.settings.mini == source.mini && segment.settings.audio == .muted)
    }
    // What's hidden or blurred stays that way.
    #expect(project.segments[2].settings.annotations == [blur])
    #expect(project.segments[3].settings.isHidden && project.segments[3].settings.annotations.isEmpty)
    #expect(project.applySettingsToLaterSegments(from: project.segments[1].id) == 0)
    #expect(project.applySettingsToLaterSegments(from: project.segments[3].id) == 0)
}
