import Foundation
import Testing
@testable import DashcamCore

private func found(_ name: String, path: String? = nil, size: Int64 = 1) throws -> FoundClip {
    let parsed = try #require(ClipName(filename: name))
    return FoundClip(
        location: ClipLocation(rootID: UUID(), path: path ?? name), camera: parsed.camera,
        start: parsed.start, utcOffset: parsed.utcOffset, fileSize: size)
}

/// Builds a name from a UTC time on 18 December 2026, for a camera four hours behind.
private func name(_ hour: Int, _ minute: Int, _ second: Int = 0, _ camera: String) -> String {
    let time = String(format: "%02d%02d%02d", hour, minute, second)
    let localHour = (hour + 20) % 24
    let localDay = hour < 4 ? 17 : 18
    let local = String(format: "%02d%02d%02d", localHour, minute, second)
    return "121826_\(time)_2612\(localDay)_\(local)_000001\(camera).MP4"
}

@Test func realFilenameIsUTCThenLocal() throws {
    let clip = try #require(ClipName(filename: "121826_155741_261218_115741_013812A.MP4"))
    #expect(clip.camera == .a)
    #expect(clip.start == Date(timeIntervalSince1970: 1_797_609_461)) // 2026-12-18T15:57:41Z
    #expect(clip.utcOffset == -4 * 3600)
}

@Test(arguments: [
    "IMG_0001.MP4", "121826_155741_261218_115741_013812C.MP4", "133226_155741_261218_115741_1A.MP4",
    "022926_155741_260229_115741_1A.MP4", "121826_155741_261225_115741_1A.MP4", "._121826_155741_261218_115741_1A.MP4",
])
func otherFilenamesAreIgnored(_ name: String) {
    #expect(ClipName(filename: name) == nil)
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
