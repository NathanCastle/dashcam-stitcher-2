import Foundation
import Testing
@testable import DashcamCore

private func found(_ name: String, path: String? = nil, size: Int64 = 1, duration: TimeInterval? = nil) throws -> FoundClip {
    let parsed = try #require(ClipName(filename: name))
    return FoundClip(
        location: ClipLocation(rootID: UUID(), path: path ?? name), camera: parsed.camera ?? .main,
        start: parsed.start, utcOffset: parsed.utcOffset, fileSize: size,
        isParking: parsed.isParking, duration: duration)
}

/// Builds a name from a UTC time on 18 December 2026, for a camera four hours behind.
private func name(_ hour: Int, _ minute: Int, _ second: Int = 0, _ camera: String) -> String {
    let time = String(format: "%02d%02d%02d", hour, minute, second)
    let localHour = (hour + 20) % 24
    let localDay = hour < 4 ? 17 : 18
    let local = String(format: "%02d%02d%02d", localHour, minute, second)
    return "121826_\(time)_2612\(localDay)_\(local)_000001\(camera).MP4"
}

@Test func pairsByTimeDespiteDifferentCounters() throws {
    let days = FootageLibrary.organize([
        try found("121826_155641_261218_115641_013811B.MP4"),
        try found("121826_155741_261218_115741_013813B.MP4"),
        try found("121826_155741_261218_115741_013812A.MP4"),
    ])
    #expect(days.count == 1)
    #expect(days[0].drives.count == 1)
    #expect(days[0].moments.map { Set($0.clips.keys) } == [[.b], [.a, .b]])
}

@Test func pairsClipsStampedASecondApart() throws {
    let days = FootageLibrary.organize([try found(name(15, 0, 0, "A")), try found(name(15, 0, 1, "B"))])
    #expect(days[0].moments.count == 1)
    #expect(days[0].moments[0].clips.count == 2)
}

@Test func eveningFootageBelongsToTheLocalDay() throws {
    let days = FootageLibrary.organize([try found(name(2, 0, 0, "A")), try found(name(15, 0, 0, "A"))])
    #expect(days.map { Calendar.utc.component(.day, from: $0.date) } == [18, 17])
}

@Test func pausesSeparateDrives() throws {
    let days = FootageLibrary.organize([
        try found(name(15, 0, 0, "A")), try found(name(15, 1, 0, "A")), try found(name(15, 10, 0, "A")),
    ])
    #expect(days[0].drives.map(\.moments.count) == [2, 1])
}

@Test func repeatedRecordingKeepsTheLargerFile() throws {
    let days = FootageLibrary.organize([
        try found(name(15, 0, 0, "A"), path: "locked", size: 5), try found(name(15, 0, 0, "A"), path: "normal", size: 9),
    ])
    #expect(days[0].moments.count == 1)
    #expect(days[0].moments[0].clips[.a]?.location.path == "normal")
}

@Test func clipLengthComesFromTheClipsThatWereOpened() throws {
    // Three-minute clips, then a pause. Only the first was opened.
    let names = ["20230115_100000_F.MP4", "20230115_100300_F.MP4", "20230115_100600_F.MP4", "20230115_103000_F.MP4"]
    let days = FootageLibrary.organize(try names.enumerated().map { try found($1, duration: $0 == 0 ? 180 : nil) })
    #expect(days[0].drives.map(\.moments.count) == [3, 1])
    #expect(days[0].drives[0].estimatedDuration == 540)
}

@Test func parkedRecordingIsKeptApartFromDriving() throws {
    let days = FootageLibrary.organize([
        try found("20230115_100000_NF.mp4"), try found("20230115_100100_NF.mp4"), try found("20230115_100200_PF.mp4"),
    ])
    #expect(days[0].drives.map(\.isParking) == [false, true])
}

@Test func lowResolutionCopiesAreIgnored() throws {
    let days = FootageLibrary.organize([
        try found("240915_143027_001_FL.MP4", size: 2), try found("240915_143027_001_FH.MP4", size: 20),
    ])
    #expect(days[0].moments.count == 1)
    #expect(days[0].moments[0].clips[.front]?.location.path == "240915_143027_001_FH.MP4")
}
