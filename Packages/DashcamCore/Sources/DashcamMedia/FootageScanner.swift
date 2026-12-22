import AVFoundation
import DashcamCore
import Foundation

public enum FootageScanner {
    /// Containers dashcams use. A few AVI files can't be played, which shows up when they're imported.
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "ts", "mts", "avi", "3gp"]
    /// Opening a few clips is enough to learn how long this dashcam's recordings are.
    private static let clipsToMeasure = 5

    struct File {
        let url: URL
        let path: String
        let size: Int64
        let modified: Date?
    }

    /// Finds dashcam clips. Names nearly always say enough, so only a few files are opened.
    ///
    /// Files with no date in their name count only when nothing else does, because a card can hold other videos.
    /// Those files all have to be opened to find out when they were recorded.
    @concurrent
    public static func scan(_ url: URL, rootID: UUID) async throws -> [FoundClip] {
        var dated: [FoundClip] = []
        var undated: [File] = []
        for file in try videos(in: url) {
            try Task.checkCancellation()
            guard let name = ClipName(filename: file.url.lastPathComponent, modified: file.modified) else {
                undated.append(file)
                continue
            }
            let folder = FolderHints(file: file, root: url)
            dated.append(FoundClip(
                location: ClipLocation(rootID: rootID, path: file.path), camera: name.camera ?? folder.camera ?? .main,
                start: name.start, utcOffset: name.utcOffset, fileSize: file.size,
                isParking: name.isParking || folder.isParking))
        }
        return dated.isEmpty
            ? try await open(undated, root: url, rootID: rootID)
            : try await measure(dated, root: url)
    }

    private static func videos(in url: URL) throws -> [File] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        func file(_ url: URL, path: String) -> File? {
            guard videoExtensions.contains(url.pathExtension.lowercased()), !url.lastPathComponent.hasPrefix("."),
                  let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true
            else { return nil }
            return File(
                url: url, path: path, size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate)
        }
        guard try url.resourceValues(forKeys: keys).isDirectory == true else {
            return [file(url, path: "")].compactMap(\.self)
        }

        // List the root first, so a missing permission is an error instead of an empty result.
        _ = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        guard let found = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants, .producesRelativePathURLs])
        else { return [] }
        var files: [File] = []
        while let next = found.nextObject() as? URL {
            try Task.checkCancellation()
            if let file = file(next, path: next.relativePath) { files.append(file) }
        }
        return files
    }

    /// What the folders holding a clip say about it. The closest folder wins.
    private struct FolderHints {
        let camera: Camera?
        let isParking: Bool

        init(file: File, root: URL) {
            // The user might have opened a folder like `Front` itself.
            var folders = file.path.split(separator: "/").dropLast().map(String.init)
            if !file.path.isEmpty { folders.insert(root.lastPathComponent, at: 0) }
            camera = folders.reversed().lazy.compactMap { Camera(folder: $0) }.first
            isParking = folders.contains(where: ClipName.isParking(folder:))
        }
    }

    // MARK: Opening files

    /// Reads the length of the largest clips, which are the ones that ran to the full length.
    private static func measure(_ clips: [FoundClip], root: URL) async throws -> [FoundClip] {
        var clips = clips
        // Parked recordings can be time-lapses, with lengths that say nothing about the rest.
        let hasDriving = clips.contains { !$0.isParking }
        let largest = clips.indices.filter { !hasDriving || !clips[$0].isParking }
            .sorted { clips[$0].fileSize > clips[$1].fileSize }
            .prefix(clipsToMeasure)
        for index in largest {
            try Task.checkCancellation()
            let path = clips[index].location.path
            let asset = AVURLAsset(url: path.isEmpty ? root : root.appending(path: path))
            if let duration = try? await asset.load(.duration).seconds, duration.isFinite, duration > 0 {
                clips[index].duration = duration
            }
        }
        return clips
    }

    private static func open(_ files: [File], root: URL, rootID: UUID) async throws -> [FoundClip] {
        // Name order settles ties, for a camera whose clock was never set.
        let files = files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        var times: [Int: Recording] = [:]
        try await withThrowingTaskGroup(of: (Int, Recording?).self) { group in
            var waiting = files.enumerated().makeIterator()
            func startNext() {
                guard let (index, file) = waiting.next() else { return }
                group.addTask {
                    try Task.checkCancellation()
                    return (index, await Recording(file))
                }
            }
            for _ in 0..<4 { startNext() }
            while let (index, recording) = try await group.next() {
                times[index] = recording
                startNext()
            }
        }

        var clips: [FoundClip] = []
        var used: [Camera: Set<Date>] = [:]
        for (index, file) in files.enumerated() {
            guard let recording = times[index] else { continue }
            let folder = FolderHints(file: file, root: root)
            let camera = folder.camera ?? .main
            // Two clips from one camera with the same start would be taken for copies.
            var start = recording.start
            while !used[camera, default: []].insert(start).inserted { start.addTimeInterval(0.001) }
            clips.append(FoundClip(
                location: ClipLocation(rootID: rootID, path: file.path), camera: camera,
                start: start, utcOffset: recording.utcOffset, fileSize: file.size,
                isParking: folder.isParking, duration: recording.duration))
        }
        return clips
    }

    /// When a file was recorded, according to its contents and the file system.
    struct Recording: Equatable {
        let start: Date
        let utcOffset: Int
        let duration: TimeInterval

        init?(_ file: File) async {
            let asset = AVURLAsset(url: file.url)
            guard let duration = try? await asset.load(.duration).seconds, duration.isFinite, duration > 0
            else { return nil }
            let created = try? await asset.load(.creationDate)?.load(.dateValue)
            self.init(created: created, modified: file.modified, duration: duration)
        }

        init?(created: Date?, modified: Date?, duration: TimeInterval, timeZone: TimeZone = .current) {
            self.duration = duration
            // Some dashcams leave the date out, which reads as 1904 or 1970.
            guard let created, created > Date(timeIntervalSince1970: 946_684_800) else {
                guard let modified else { return nil }
                start = modified.addingTimeInterval(-duration)
                utcOffset = timeZone.secondsFromGMT(for: modified)
                return
            }
            // Many dashcams write local time here, although it should be UTC. If it agrees with the file's own date,
            // it's UTC. Otherwise show it as it is.
            let sinceCreated = modified.map { $0.timeIntervalSince(created) } ?? .infinity
            utcOffset = abs(sinceCreated) < duration + 300 ? timeZone.secondsFromGMT(for: created) : 0
            // Some write the time recording ended. The file was last changed then too, give or take a time zone.
            let isEnd = sinceCreated.isFinite && duration > 10
                && abs(sinceCreated - (sinceCreated / 900).rounded() * 900) < 5
            start = isEnd ? created.addingTimeInterval(-duration) : created
        }
    }
}
