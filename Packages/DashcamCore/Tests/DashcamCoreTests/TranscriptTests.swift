import Foundation
import Testing
@testable import DashcamCore

@Test func wordsBecomeLinesAtSentencesAndPauses() {
    let words = [
        (0.0, 0.4, "Look"), (0.4, 0.6, " out."), (0.6, 0.6, " "), (0.7, 1.0, "That"), (1.0, 1.4, " van"),
        (5.0, 5.5, " wow"), (6.0, 6.1, " "),
    ].map { SpokenLine(start: $0.0, end: $0.1, text: $0.2) }
    #expect(SpokenLine.lines(from: words) == [
        SpokenLine(start: 0, end: 0.6, text: "Look out."),
        SpokenLine(start: 0.7, end: 1.4, text: "That van"),
        SpokenLine(start: 5, end: 6.1, text: "wow"),
    ])
}

@Test func transcriptFollowsTheEdit() {
    let root = FootageRoot(name: "Card", bookmark: Data())
    func clip(_ name: String, audio: Bool = true) -> Clip {
        Clip(location: ClipLocation(rootID: root.id, path: name), frameCount: 300, hasAudio: audio)
    }
    let start = Date(timeIntervalSince1970: 1_797_609_461)
    var project = Project()
    project.add([
        Moment(start: start, utcOffset: 0, clips: [.a: clip("1A"), .b: clip("1B")]),
        Moment(start: start.addingTimeInterval(10), utcOffset: 0, clips: [.a: clip("2A", audio: false), .b: clip("2B")]),
    ], roots: [root])
    let spoken = [
        ClipLocation(rootID: root.id, path: "1A"): [
            SpokenLine(start: 1, end: 2, text: "one"), SpokenLine(start: 4, end: 8, text: "across")],
        ClipLocation(rootID: root.id, path: "1B"): [SpokenLine(start: 1, end: 2, text: "same again")],
        ClipLocation(rootID: root.id, path: "2B"): [SpokenLine(start: 2, end: 3, text: "two")],
    ]
    func shown() -> [String] { project.transcript(from: spoken).map { "\($0.timelineFrame) \($0.text)" } }
    #expect(shown() == ["30 one", "120 across", "360 two"])

    // The split is inside "across", which is mostly after it.
    project.split(at: 150)
    #expect(shown() == ["30 one", "150 across", "360 two"])
    project.duplicate(project.segments[0].id)
    #expect(shown() == ["30 one", "180 one", "300 across", "510 two"])
    project.update(project.segments[0].id) { $0.isHidden = true }
    let entries = project.transcript(from: spoken)
    #expect(entries.map(\.isHidden) == [true, false, false, false])
    #expect(Set(entries.map(\.id)).count == 4)
    project.remove(project.segments[2].id)
    #expect(shown() == ["30 one", "180 one"])
}
