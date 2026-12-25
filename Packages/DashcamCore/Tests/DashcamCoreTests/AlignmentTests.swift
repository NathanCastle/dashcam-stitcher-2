import Foundation
import Testing
@testable import DashcamCore

private let root = FootageRoot(name: "Card", bookmark: Data())
private let epoch = Date(timeIntervalSince1970: 1_797_609_461)

/// Builds a found clip from when it started, in seconds. `length` is only what the scan knows.
private func found(
    _ camera: Camera, _ second: Double, length: Double? = nil, parking: Bool = false, size: Int64 = 1, path: String? = nil
) -> FoundClip {
    FoundClip(
        location: ClipLocation(rootID: root.id, path: path ?? "\(camera.rawValue)\(second)"), camera: camera,
        start: epoch.addingTimeInterval(second), utcOffset: 0, fileSize: size, isParking: parking, duration: length)
}

private func found(names: [String]) throws -> [FoundClip] {
    try names.map { name in
        let parsed = try #require(ClipName(filename: name))
        return FoundClip(
            location: ClipLocation(rootID: root.id, path: name), camera: parsed.camera ?? .main, start: parsed.start,
            utcOffset: parsed.utcOffset, fileSize: 1, isParking: parsed.isParking)
    }
}

/// What each moment holds, such as `["A0 B3", "A60 B60"]`.
private func pairs(_ clips: [FoundClip]) -> [String] {
    FootageLibrary.pair(clips).map { moment in
        moment.clips.sorted { $0.key < $1.key }.map {
            "\($0.key.rawValue)\(Int($0.value.start.timeIntervalSince(epoch)))"
        }.joined(separator: " ")
    }
}

/// Lines up clips given as when each was stamped and how long it is, in seconds.
private func align(_ clips: [Camera: (Double, Double)]) -> [Moment] {
    Moment.aligned(utcOffset: 0, clips: Dictionary(uniqueKeysWithValues: clips.map { camera, clip in
        (camera, (
            start: epoch.addingTimeInterval(clip.0),
            clip: Clip(
                location: ClipLocation(rootID: root.id, path: "\(camera.rawValue)\(clip.0)"),
                frameCount: Frames.count(seconds: clip.1), hasAudio: true)))
    }))
}

private func project(_ moments: [Moment]) -> Project {
    var project = Project()
    project.add(moments, roots: [root])
    return project
}

// MARK: Matching by name

/// Every power-on on a real Miofive S1 card, with the next pair. The second camera is stamped 3 or 4 seconds later.
@Test(arguments: [
    ["121626_163805_261216_123805_013610A", "121626_163808_261216_123808_013611B",
     "121626_163904_261216_123904_013612A", "121626_163904_261216_123904_013613B"],
    ["121626_213334_261216_173334_013646A", "121626_213337_261216_173337_013647B",
     "121626_213434_261216_173434_013648A", "121626_213435_261216_173435_013649B"],
    ["121826_122650_261218_082650_013672A", "121826_122654_261218_082654_013673B",
     "121826_122748_261218_082748_013674A", "121826_122748_261218_082748_013675B"],
    ["121826_124553_261218_084553_013704A", "121826_124556_261218_084556_013705B",
     "121826_124654_261218_084654_013706A", "121826_124654_261218_084654_013707B"],
    ["121826_125835_261218_085835_013726A", "121826_125838_261218_085838_013727B",
     "121826_125934_261218_085934_013728A", "121826_125935_261218_085935_013729B"],
    ["121826_151841_261218_111841_013744A", "121826_151844_261218_111844_013745B",
     "121826_151941_261218_111941_013746A", "121826_151942_261218_111942_013747B"],
    ["121826_153840_261218_113840_013774A", "121826_153843_261218_113843_013775B",
     "121826_153941_261218_113941_013776A", "121826_153941_261218_113941_013777B"],
    ["122026_191650_261220_151650_013814A", "122026_191654_261220_151654_013815B",
     "122026_191749_261220_151749_013816A", "122026_191750_261220_151750_013817B"],
    ["122126_202617_261221_162617_013816A", "122126_202620_261221_162620_013817B",
     "122126_202716_261221_162716_013818A", "122126_202716_261221_162716_013819B"],
])
func realPowerOnsArePaired(_ names: [String]) throws {
    let days = FootageLibrary.organize(try found(names: names.map { $0 + ".MP4" }))
    #expect(days.count == 1)
    #expect(days[0].drives.count == 1)
    #expect(days[0].moments.map { Set($0.clips.keys) } == [[.a, .b], [.a, .b]])
}

@Test(arguments: [
    ["2026_1204_165445_034264F.MP4", "2026_1204_165449_034265R.MP4"], // Viofo
    ["20250722_110221_NF.mp4", "20250722_110224_NR.mp4"], // BlackVue
    ["NO20230115-143022-000123F.mp4", "NO20230115-143027-000124B.mp4"], // 70mai
    ["20230115_143022_0001_N_A.MP4", "20230115_143025_0001_N_B.MP4", "20230115_143028_0001_N_C.MP4"], // Vantrue
    ["2023-01-15_14-30-22-front.mp4", "2023-01-15_14-30-24-back.mp4", "2023-01-15_14-30-25-left_repeater.mp4",
     "2023-01-15_14-30-26-right_repeater.mp4"], // Tesla
    ["20230115_235958_F.MP4", "20230116_000002_R.MP4"], // Across midnight
])
func otherBrandsArePaired(_ names: [String]) throws {
    let days = FootageLibrary.organize(try found(names: names))
    #expect(days.count == 1)
    #expect(days[0].moments.map(\.clips.count) == [names.count])
}

@Test(arguments: [0, 0.5, 1, 1.001, 2, 3, 4, 9.9, 15, 29.9])
func lateCamerasArePaired(_ late: Double) {
    let clips = [found(.a, 0), found(.b, late), found(.a, 60), found(.b, 60)]
    #expect(FootageLibrary.pair(clips).map(\.clips.count) == [2, 2])
    // Either camera can be the late one, and the files can be found in any order.
    let swapped = [found(.a, 60), found(.a, late), found(.b, 60), found(.b, 0)]
    #expect(FootageLibrary.pair(swapped).map(\.clips.count) == [2, 2])
    #expect(FootageLibrary.pair(swapped)[0].start == epoch)
}

@Test func missingClipsDoNotShiftThePairsAfterThem() {
    // One is missing at the start, in the middle, or at the end.
    #expect(pairs([found(.b, 0), found(.a, 60), found(.b, 60)]) == ["B0", "A60 B60"])
    #expect(pairs([found(.a, 0), found(.b, 3), found(.a, 60), found(.a, 120), found(.b, 121)]) == ["A0 B3", "A60", "A120 B121"])
    #expect(pairs([found(.a, 0), found(.b, 3), found(.b, 60)]) == ["A0 B3", "B60"])
    // Cameras that take turns are a minute apart, so they're separate.
    #expect(pairs([found(.a, 0), found(.b, 60), found(.a, 120)]) == ["A0", "B60", "A120"])
}

@Test func aLateClipGoesWithTheNearestMoment() {
    // B at 9 could be late for A at 0, but it's closer to A at 12.
    #expect(pairs([found(.a, 0), found(.b, 9), found(.a, 12), found(.a, 24)]) == ["A0", "A12 B9", "A24"])
    // A tie goes to the earlier one, because late is what cameras usually are.
    #expect(pairs([found(.a, 0), found(.b, 6), found(.a, 12)]) == ["A0 B6", "A12"])
    // The nearer moment already has a B.
    #expect(pairs([found(.a, 0), found(.b, 5), found(.a, 8), found(.b, 8)]) == ["A0 B5", "A8 B8"])
}

@Test func aLateClipIsNotTakenByTheNextPair() {
    // B at 3 is only a second before A at 4, but that one has its own B.
    #expect(pairs([found(.a, 0), found(.b, 3), found(.a, 4), found(.b, 4)]) == ["A0 B3", "A4 B4"])
}

@Test func quickRestartsStaySeparate() {
    // The car was started, stopped and started again.
    #expect(pairs([found(.a, 0), found(.b, 3), found(.a, 8), found(.b, 11)]) == ["A0 B3", "A8 B11"])
    #expect(pairs([found(.a, 0), found(.b, 3), found(.a, 14), found(.b, 18), found(.a, 73), found(.b, 74)])
        == ["A0 B3", "A14 B18", "A73 B74"])
}

@Test func threeCamerasCanAllStartAtDifferentTimes() {
    #expect(pairs([found(.a, 0), found(.b, 4), found(.c, 6), found(.a, 60), found(.b, 60), found(.c, 61)])
        == ["A0 B4 C6", "A60 B60 C61"])
    #expect(pairs([found(.a, 0), found(.b, 3), found(.c, 3)]) == ["A0 B3 C3"])
    #expect(pairs([found(.a, 0), found(.b, 0), found(.c, 5)]) == ["A0 B0 C5"])
}

@Test func oneCameraIsNeverJoinedToItself() {
    #expect(pairs([found(.a, 0), found(.a, 3), found(.a, 6)]) == ["A0", "A3", "A6"])
    #expect(pairs([found(.main, 0), found(.main, 4)]) == ["Main0", "Main4"])
}

@Test func clipsKnownNotToOverlapStaySeparate() {
    #expect(pairs([found(.a, 0, length: 4), found(.b, 5, length: 60)]) == ["A0", "B5"])
    #expect(pairs([found(.a, 0, length: 6), found(.b, 5, length: 60)]) == ["A0 B5"])
}

@Test func parkingAndDrivingAreNotJoined() {
    #expect(pairs([found(.a, 0), found(.b, 3, parking: true)]) == ["A0", "B3"])
    #expect(pairs([found(.a, 0, parking: true), found(.b, 3, parking: true)]) == ["A0 B3"])
}

@Test func howLateACameraCanBeDependsOnTheClipLength() {
    // With three-minute clips, 80 seconds late is still nearer this one than the next. With one-minute clips it isn't.
    #expect(pairs([found(.a, 0, length: 180), found(.b, 80), found(.a, 180)]) == ["A0 B80", "A180"])
    #expect(pairs([found(.a, 0, length: 60), found(.b, 40), found(.a, 60)]) == ["A0", "A60 B40"])
    // Short clips still allow for a slow start.
    #expect(pairs([found(.a, 0, length: 7), found(.b, 4, length: 3)]) == ["A0 B4"])
}

@Test func copiesOfALateClipKeepTheLargerFile() {
    let moments = FootageLibrary.pair([
        found(.a, 0), found(.b, 3, size: 5, path: "Emr/B"), found(.b, 3, size: 9, path: "Normal/B"),
    ])
    #expect(moments.count == 1)
    #expect(moments[0].clips[.b]?.location.path == "Normal/B")
}

@Test func aPairCanBeSplitBetweenFolders() {
    #expect(pairs([found(.a, 0, path: "Emr/A"), found(.b, 3, path: "Normal/B")]) == ["A0 B3"])
}

@Test func listedLengthCountsFromTheFirstCamera() {
    #expect(FootageLibrary.pair([found(.a, 0), found(.b, 10, length: 50)])[0].estimatedDuration == 60)
}

@Test func nothingToPairIsFine() {
    #expect(FootageLibrary.pair([]).isEmpty)
    #expect(FootageLibrary.organize([]).isEmpty)
    #expect(Moment.aligned(utcOffset: 0, clips: [:]).isEmpty)
    #expect(align([.a: (0, 0)]).isEmpty)
}

// MARK: Lining up by length

/// Stamps and lengths from the same card. The clock burned into the picture confirms the second camera is late by about
/// the difference in length, and not by the difference between the names.
@Test(arguments: [(3.0, 58.0, 2.0), (4, 57, 3), (4, 58, 2)])
func realLateCamerasEndWithTheOther(_ stamped: Double, _ length: Double, _ late: Double) {
    let moments = align([.a: (0, 60), .b: (stamped, length)])
    #expect(moments.count == 1)
    #expect(moments[0].clips[.b]?.delay == Int(late * 30))
    #expect(moments[0].frameCount == 1800)
    #expect(moments[0].clips[.b]?.end == 1800)
}

@Test func camerasThatStartTogetherAreNotMoved() {
    // Shorter at the end, as when the dashcam loses power.
    for late in [0, 0.5, 1] {
        let moment = align([.a: (0, 45.1), .b: (late, 44.2)])[0]
        #expect(moment.clips.values.allSatisfy { $0.delay == 0 })
        #expect(moment.clips[.b]?.frameCount == 1326)
    }
}

@Test func theNameDecidesWhenTheLengthsDoNotFit() {
    // B stopped early as well as starting late.
    #expect(align([.a: (0, 60), .b: (4, 20)])[0].clips[.b]?.delay == 120)
    // B was plugged in halfway through.
    #expect(align([.a: (0, 60), .b: (29, 30)])[0].clips[.b]?.delay == 900)
}

@Test func aCameraThatKeepsRunningLateDoesNotRepeat() {
    // B is always 3 seconds behind. Its last 3 seconds are also the start of the next moment.
    let moment = align([.a: (0, 60), .b: (3, 60)])[0]
    #expect(moment.clips[.b]?.delay == 90)
    #expect(moment.clips[.b]?.frameCount == 1710)
    #expect(moment.frameCount == 1800)
}

@Test func footageOnlyTheLateCameraHasIsKept() {
    // A failed after 10 seconds.
    let moment = align([.a: (0, 10), .b: (3, 57)])[0]
    #expect(moment.clips[.b]?.delay == 90)
    #expect(moment.clips[.b]?.frameCount == 1710)
    #expect(moment.frameCount == 1800)
}

@Test func clipsThatDoNotOverlapBecomeSeparateMoments() {
    let moments = align([.a: (0, 4), .b: (9, 50), .c: (12, 47)])
    #expect(moments.map { Set($0.clips.keys) } == [[.a], [.b, .c]])
    #expect(moments[1].start == epoch.addingTimeInterval(9))
    #expect(moments[1].clips[.b]?.delay == 0)
    #expect(moments[1].clips[.c]?.delay == 90)
}

@Test func aMomentStartsWithItsFirstReadableClip() {
    // A was damaged, so only B is left.
    let moments = align([.a: (0, 0), .b: (3, 58)])
    #expect(moments.count == 1)
    #expect(moments[0].start == epoch.addingTimeInterval(3))
    #expect(moments[0].clips[.b]?.delay == 0)
    #expect(moments[0].frameCount == 1740)
}

@Test func threeCamerasLineUpSeparately() {
    let clips = align([.a: (0, 60), .b: (3, 58), .c: (7, 53)])[0].clips
    #expect(clips.mapValues(\.delay) == [.a: 0, .b: 60, .c: 210])
    #expect(clips.values.allSatisfy { $0.end == 1800 })
}

// MARK: Using a late camera

private func lateProject(audio: AudioChoice = .camera(.a)) -> Project {
    var project = project(align([.a: (0, 60), .b: (3, 58)]) + align([.a: (58, 60), .b: (58, 60)]))
    project.update(project.segments[0].id) { $0.showsMini = true; $0.audio = audio }
    return project
}

@Test func theMiniViewAppearsWhenTheLateCameraStarts() {
    let project = lateProject()
    #expect(project.segments.map(\.frameCount) == [3600])
    let slices = RenderPlan(project: project).slices
    #expect(slices.map(\.frameCount) == [60, 1740, 1800])
    #expect(slices.map(\.fullscreen) == [.a, .a, .a])
    #expect(slices.map(\.miniCamera) == [nil, .b, .b])
    #expect(slices.map(\.outputStart) == [0, 60, 1800])
}

@Test func theOtherCameraFillsInUntilTheLateOneStarts() {
    var project = lateProject(audio: .camera(.b))
    project.update(project.segments[0].id) { $0.showsMini = false; $0.fullscreen = .b }
    let slices = RenderPlan(project: project).slices
    #expect(slices.map(\.fullscreen) == [.a, .b, .b])
    #expect(slices.map(\.audio) == [.a, .b, .b])
}

@Test func splittingBeforeAndAfterTheLateStartWorks() {
    for frame in [1, 59, 60, 61, 1799, 1800, 1801] {
        var project = lateProject()
        project.split(at: frame)
        let plan = RenderPlan(project: project)
        #expect(plan.frameCount == 3600)
        #expect(plan.slices.allSatisfy { ($0.sourceOffset >= 60 || $0.momentIndex == 1) == ($0.miniCamera == .b) })
        project.merge(near: frame)
        #expect(project.segments.count == 1)
    }
}

@Test func speechFromALateCameraIsPlacedWhereItPlays() {
    // Only the late camera has a microphone.
    var moments = align([.a: (0, 60), .b: (3, 58)])
    let clips = moments[0].clips.mapValues {
        Clip(location: $0.location, frameCount: $0.frameCount, hasAudio: $0.delay > 0, delay: $0.delay)
    }
    moments = [Moment(start: epoch, utcOffset: 0, clips: clips)]
    let spoken = [ClipLocation(rootID: root.id, path: "B3.0"): [SpokenLine(start: 1, end: 2, text: "hello")]]
    #expect(project(moments).transcript(from: spoken).map(\.timelineFrame) == [90])
}

@Test func actionFromALateCameraIsPlacedWhereItPlays() throws {
    // The front camera is the one that's watched, and it can be the late one.
    let project = project(align([.front: (3, 58), .rear: (0, 60)]))
    var movement = Array(repeating: 0.0, count: 120)
    movement[0] = 0.9
    movement[4] = 0.9
    let track = project.action(from: [ClipLocation(rootID: root.id, path: "Front3.0"): ClipAction(movement: movement)])
    #expect(track.movement.map(\.start) == [60, 120])
}

@Test func delaysSurviveSavingAndOlderEditsStillOpen() throws {
    let project = lateProject()
    #expect(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project)) == project)
    let old = #"{"location":{"rootID":"\#(root.id)","path":"x"},"frameCount":900,"hasAudio":true}"#
    let clip = try JSONDecoder().decode(Clip.self, from: Data(old.utf8))
    #expect(clip.delay == 0 && clip.frameCount == 900)
}

@Test func addingTheSameLateFootageAgainChangesNothing() {
    var project = lateProject()
    let before = project
    project.add(align([.a: (0, 60), .b: (3, 58)]), roots: [root])
    #expect(project == before)
}

// MARK: Simulated drives

private struct Random: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 { // SplitMix64
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Makes up drives with late cameras, clock errors and missing files, then checks what must always be true.
@Test(arguments: 0..<300)
func simulatedDrivesPlayOnceWithoutGaps(_ seed: Int) throws {
    var random = Random(state: UInt64(seed))
    let cameras: [Camera] = Bool.random(using: &random) ? [.a, .b] : [.front, .rear, .interior]
    let length = [60.0, 120, 180].randomElement(using: &random)!
    let losesFiles = seed % 3 == 0
    var clips: [FoundClip] = []
    var lengths: [ClipLocation: Double] = [:]
    var expected = 0.0
    var clock = 0.0
    var pairsMade = 0
    for _ in 0..<Int.random(in: 1...4, using: &random) {
        let count = Int.random(in: 1...6, using: &random)
        let lateness = cameras.map { $0 == cameras[0] ? 0 : Double(Int.random(in: 0...6, using: &random)) }
        for index in 0..<count {
            let isLast = index == count - 1
            let full = isLast ? Double(Int.random(in: 20...Int(length), using: &random)) : length
            for (camera, late) in zip(cameras, lateness) {
                if losesFiles, Int.random(in: 0..<8, using: &random) == 0 { continue }
                let late = index == 0 ? late : 0
                // Names are whole seconds, and the clock can change between two cameras starting.
                let error = late > 1 ? Double(Int.random(in: 0...1, using: &random)) : 0
                let clip = found(camera, clock + late + error)
                clips.append(clip)
                lengths[clip.location] = full - (late > 1 ? late : 0)
            }
            clock += full
            expected += full
            pairsMade += 1
        }
        clock += Double(Int.random(in: 100...4000, using: &random))
    }
    clips.shuffle(using: &random)

    let found = FootageLibrary.pair(clips)
    // Every clip is used exactly once, and no camera twice in a moment.
    #expect(found.flatMap(\.clips.values).map(\.location.path).sorted() == clips.map(\.location.path).sorted())
    #expect(found.allSatisfy { moment in moment.clips.allSatisfy { $0.key == $0.value.camera } })
    #expect(found.map(\.start) == found.map(\.start).sorted())

    let moments = found.flatMap { moment in
        Moment.aligned(utcOffset: 0, clips: moment.clips.mapValues { clip in
            (start: clip.start, clip: Clip(
                location: clip.location, frameCount: Frames.count(seconds: lengths[clip.location] ?? 0), hasAudio: true))
        })
    }
    #expect(moments.reduce(0) { $0 + $1.clips.count } == clips.count)
    for moment in moments {
        #expect(moment.clips.values.contains { $0.delay == 0 })
        #expect(moment.clips.values.allSatisfy { $0.delay >= 0 && $0.frameCount > 0 })
        #expect((0..<moment.frameCount).allSatisfy { !moment.cameras(at: $0).isEmpty })
    }
    // Moments never cover the same time twice. The clock error is all the slack there is.
    for (one, next) in zip(moments, moments.dropFirst()) {
        #expect(next.start.timeIntervalSince(one.start) + 2 >= Frames.seconds(one.frameCount))
    }

    var project = project(moments)
    for segment in project.segments {
        project.update(segment.id) { $0.showsMini = true; $0.fullscreen = cameras[1]; $0.audio = .camera(cameras[1]) }
    }
    let plan = RenderPlan(project: project)
    #expect(plan.frameCount == project.frameCount)
    for slice in plan.slices {
        let moment = project.moments[slice.momentIndex]
        #expect(slice.available.contains(slice.fullscreen))
        #expect(slice.audio.map(slice.available.contains) == true)
        #expect(slice.available == moment.cameras(at: slice.sourceOffset))
        #expect(slice.available == moment.cameras(at: slice.sourceOffset + slice.frameCount - 1))
    }
    if !losesFiles {
        #expect(moments.count == pairsMade)
        #expect(moments.allSatisfy { $0.clips.count == cameras.count })
        #expect(abs(Frames.seconds(plan.frameCount) - expected) < 0.1)
    }
}

