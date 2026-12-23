import Foundation
import Testing
@testable import DashcamCore

private func motion(seconds: Int, rocking: Range<Int>, degrees: Double) -> [CameraMotion?] {
    // One full lean each way every two seconds.
    func angle(_ index: Int) -> Double {
        rocking.contains(index / 10) ? degrees * sin(Double(index) * .pi / 10) : 0
    }
    return (0..<seconds * 10).map { $0 == 0 ? nil : CameraMotion(roll: angle($0) - angle($0 - 1), pitch: 0) }
}

@Test func onlyRockingScores() {
    let scores = CameraMotion.scores(motion(seconds: 40, rocking: 20..<26, degrees: 8)) { _ in 2 }
    #expect(scores.count == 80)
    #expect(scores[0..<34].allSatisfy { $0 == 0 })
    #expect(scores[42..<50].allSatisfy { $0 > 0.6 })
    #expect(scores[70...].allSatisfy { $0 == 0 })
}

@Test func roadSpeedsDoNotScore() {
    let rocking = motion(seconds: 20, rocking: 0..<20, degrees: 8)
    #expect(CameraMotion.scores(rocking) { _ in 20 }.allSatisfy { $0 == 0 })
    #expect(CameraMotion.scores(rocking) { _ in nil }.contains { $0 > 0.6 })
    #expect(CameraMotion.weight(speed: 6) == 1 && CameraMotion.weight(speed: 9) == 0.5)
}

@Test func lostPicturesDoNotScore() {
    var still = motion(seconds: 20, rocking: 0..<0, degrees: 0)
    still[100] = CameraMotion(roll: 60, pitch: -40)
    still[120] = nil
    #expect(CameraMotion.scores(still) { _ in 2 }.allSatisfy { $0 == 0 })
    #expect(CameraMotion.scores([]) { _ in 2 }.isEmpty)
}

@Test func actionFollowsTheEdit() {
    let root = FootageRoot(name: "Card", bookmark: Data())
    func location(_ name: String) -> ClipLocation { ClipLocation(rootID: root.id, path: name) }
    func clip(_ name: String) -> Clip { Clip(location: location(name), frameCount: 600, hasAudio: true) }
    let start = Date(timeIntervalSince1970: 1_797_609_461)
    var project = Project()
    project.add([
        Moment(start: start, utcOffset: 0, clips: [.a: clip("1A"), .b: clip("1B")]),
        Moment(start: start.addingTimeInterval(20), utcOffset: 0, clips: [.a: clip("2A")]),
    ], roots: [root])
    var movement = Array(repeating: 0.0, count: 40)
    movement[4] = 0.9 // 2 s
    movement[8] = 0.8 // 4 s, close enough to be the same moment
    movement[30] = 0.3 // 15 s, too gentle to jump to
    let found = [
        location("1A"): ClipAction(movement: movement, water: [10, 15]),
        location("1B"): ClipAction(movement: Array(repeating: 1, count: 40)),
        location("2A"): ClipAction(movement: movement, water: [0]),
    ]

    var track = project.action(from: found)
    #expect(track.movement.map(\.start) == [60, 120, 450, 660, 720, 1050])
    // Water carries on from one clip into the next.
    #expect(track.water == [300..<750])
    #expect(track.moments == [60, 300, 660])
    #expect(track.moment(after: 60) == 300 && track.moment(before: 60) == nil && track.moment(before: 301) == 300)

    // Cut inside the water, then leave out the start.
    project.split(at: 400)
    project.remove(project.segments[0].id)
    track = project.action(from: found)
    #expect(track.water == [0..<350])
    #expect(track.movement.map(\.start) == [50, 260, 320, 650])
    project.duplicate(project.segments[0].id)
    #expect(project.action(from: found).movement.count == 8)
}

@Test func jumpingSkipsRepeats() {
    let location = ClipLocation(rootID: UUID(), path: "A")
    var project = Project()
    project.add([Moment(
        start: .now, utcOffset: 0, clips: [.a: Clip(location: location, frameCount: 1800, hasAudio: true)])], roots: [])
    var movement = Array(repeating: 0.0, count: 120)
    movement[4] = 1 // 2 s, just after the first water
    // Water is missed once at 5 s, and really gone from 15 s to 40 s.
    let found = [location: ClipAction(movement: movement, water: [0, 10, 40])]
    let track = project.action(from: found)
    #expect(track.water.map(\.lowerBound) == [0, 300, 1200])
    #expect(track.moments == [0, 1200])
}

@Test func theFrontCameraIsWatched() {
    func clip(_ name: String) -> Clip {
        Clip(location: ClipLocation(rootID: UUID(), path: name), frameCount: 30, hasAudio: false)
    }
    func watched(_ clips: [Camera: Clip]) -> String? {
        Moment(start: .now, utcOffset: 0, clips: clips).watchedClip?.location.path
    }
    #expect(watched([.b: clip("b"), .a: clip("a")]) == "a")
    #expect(watched([.main: clip("main"), .front: clip("front")]) == "front")
    #expect(watched([.b: clip("b")]) == "b")
}
