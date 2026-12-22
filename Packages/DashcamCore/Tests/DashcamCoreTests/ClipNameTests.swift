import Foundation
import Testing
@testable import DashcamCore

@Test func realFilenameIsUTCThenLocal() throws {
    let clip = try #require(ClipName(filename: "121826_155741_261218_115741_013812A.MP4"))
    #expect(clip.camera == .a)
    #expect(clip.start == Date(timeIntervalSince1970: 1_797_609_461)) // 2026-12-18T15:57:41Z
    #expect(clip.utcOffset == -4 * 3600)
}

/// Collected from manuals, forums and other dashcam software. Only the A/B one above is checked against real footage.
@Test(arguments: [
    ("2026_1204_165445_034264F.MP4", "2026-12-04T16:54:45Z", .front, false), // Viofo
    ("2026_1204_165445_034265PR.MP4", "2026-12-04T16:54:45Z", .rear, true),
    ("20261204165445_034264T.MP4", "2026-12-04T16:54:45Z", .telephoto, false),
    ("20250722_110221_NF.mp4", "2025-07-22T11:02:21Z", .front, false), // BlackVue
    ("20250722_110221_PR.mp4", "2025-07-22T11:02:21Z", .rear, true),
    ("20250722_110221_EI.mp4", "2025-07-22T11:02:21Z", .interior, false),
    ("20250722_110221_NFS.mp4", "2025-07-22T11:02:21Z", .front, false),
    ("20250722_110221_N.mp4", "2025-07-22T11:02:21Z", nil, false),
    ("NO20230115-143022-000123F.mp4", "2023-01-15T14:30:22Z", .front, false), // 70mai
    ("PA20230115-143022-000123B.mp4", "2023-01-15T14:30:22Z", .b, true),
    ("REC_2023_01_15_14_30_22_F.MP4", "2023-01-15T14:30:22Z", .front, false), // Thinkware
    ("240915_143027_001_FH.MP4", "2024-09-15T14:30:27Z", .front, false), // Nextbase
    ("240915_143027_001_RL.MP4", "2024-09-15T14:30:27Z", .rear, false),
    ("20230115_143022_0001_N_C.MP4", "2023-01-15T14:30:22Z", .c, false), // Vantrue
    ("2023-01-15_14-30-22-front.mp4", "2023-01-15T14:30:22Z", .front, false), // Tesla
    ("2023-01-15_14-30-22-left_repeater.mp4", "2023-01-15T14:30:22Z", .left, false),
    ("2023-01-15_14-30-22-right_pillar.mp4", "2023-01-15T14:30:22Z", .rightPillar, false),
    ("20230115143022_0060.mp4", "2023-01-15T14:30:22Z", nil, false), // DDPai
    ("FILE230115-143022F.MOV", "2023-01-15T14:30:22Z", .front, false),
    ("01152023_143022_B.ts", "2023-01-15T14:30:22Z", .b, false),
    ("20230115_143022_F 2.mp4", "2023-01-15T14:30:22Z", .front, false), // A Finder copy
] as [(String, String, Camera?, Bool)])
func readsOtherConventions(_ name: String, _ start: String, _ camera: Camera?, _ isParking: Bool) throws {
    let clip = try #require(ClipName(filename: name))
    #expect(clip.start == (try Date(start, strategy: .iso8601)))
    #expect(clip.utcOffset == 0)
    #expect(clip.camera == camera)
    #expect(clip.isParking == isParking)
}

@Test(arguments: [
    "IMG_0001.MP4", "GRMN0001.MP4", "holiday.mp4", "20231315_143022.mp4", "20230229_143022.mp4",
    "9920230115143022.mp4", "._121826_155741_261218_115741_1A.MP4",
])
func namesWithoutATimeAreIgnored(_ name: String) {
    #expect(ClipName(filename: name) == nil)
}

@Test func fileDateSettlesAnUnclearOrder() throws {
    let modified = try Date("2026-10-09T14:31:00Z", strategy: .iso8601)
    let clip = try #require(ClipName(filename: "100926_143022A.MP4", modified: modified))
    #expect(clip.start == (try Date("2026-10-09T14:30:22Z", strategy: .iso8601)))
}

@Test(arguments: [
    ("Front", .front), ("DCIMB", .b), ("Movie_R", .rear), ("Cabin", .interior), ("Movie", nil), ("Normal", nil),
    ("DCIM", nil), ("100MEDIA", nil), ("Event", nil), ("RO", nil),
] as [(String, Camera?)])
func readsCameraFolders(_ name: String, _ camera: Camera?) {
    #expect(Camera(folder: name) == camera)
}

@Test func parkingFolders() {
    #expect(["Parking", "park", "Parking_rec", "TimeLapse"].allSatisfy(ClipName.isParking(folder:)))
    #expect(!["Normal", "Parker trip", "DCIM"].contains(where: ClipName.isParking(folder:)))
}
