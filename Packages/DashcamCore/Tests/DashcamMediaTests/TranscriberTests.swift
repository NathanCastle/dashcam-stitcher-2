#if os(macOS)
import AVFoundation
import DashcamCore
import Testing
@testable import DashcamMedia

/// Speaks a sentence into a movie's sound track, after two seconds of silence, and reads it back.
/// Passes without checking anything where the speech model isn't installed.
@Test func speechBecomesTimedLines() async throws {
    guard let transcriber = await Transcriber(), transcriber.isInstalled else { return }
    let folder = FileManager.default.temporaryDirectory.appending(path: "dashcam-speech-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "speech.m4a")
    let say = Process()
    say.executableURL = URL(filePath: "/usr/bin/say")
    say.arguments = ["-v", "Samantha", "-o", file.path, "--data-format=aac",
                     "[[slnc 2000]] Watch out for the white van. [[slnc 3000]] That was very close."]
    try say.run()
    say.waitUntilExit()
    try #require(say.terminationStatus == 0)

    let asset = AVURLAsset(url: file)
    let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
    let range = try await track.load(.timeRange)
    let clip = ClipStore.LoadedClip(
        asset: asset, video: track, audio: track, videoRange: range, audioRange: range, naturalSize: .zero, transform: .identity)
    try await transcriber.prepare()
    let lines = try await transcriber.lines(in: clip)
    #expect(lines.count == 2, "\(lines)")
    let first = try #require(lines.first), last = try #require(lines.last)
    #expect(first.text.localizedCaseInsensitiveContains("white van") && abs(first.start - 2) < 0.7, "\(first)")
    #expect(last.text.localizedCaseInsensitiveContains("close") && last.start > first.end + 2, "\(last)")
}

/// Set `SHOW_TRANSCRIPT` to print what the sample clips say.
@Test(.enabled(if: ProcessInfo.processInfo.environment["SHOW_TRANSCRIPT"] != nil))
func sampleFootageTranscribes() async throws {
    let folder = URL(filePath: #filePath).appending(path: "../../../../../example_footage").standardizedFileURL
    let root = FootageRoot(name: "Samples", bookmark: Data())
    let store = ClipStore()
    await store.setRoot(root.id, url: folder)
    let transcriber = try #require(await Transcriber())
    try await transcriber.prepare()
    for name in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() where name.hasSuffix("MP4") {
        let started = ContinuousClock.now
        let lines = try await transcriber.lines(in: store.clip(at: ClipLocation(rootID: root.id, path: name)))
        print(name.suffix(12), "took", ContinuousClock.now - started)
        for line in lines { print(String(format: "  %5.1f–%5.1f", line.start, line.end), line.text) }
    }
}
#endif
