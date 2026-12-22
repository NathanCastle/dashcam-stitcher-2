import DashcamCore
import Foundation

public enum FootageScanner {
    /// Finds dashcam clips by name alone. No media is opened, so scanning a full card is quick.
    @concurrent
    public static func scan(_ url: URL, rootID: UUID) async throws -> [FoundClip] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        let rootValues = try url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        guard rootValues.isDirectory == true else {
            return [clip(at: url, path: "", rootID: rootID, size: rootValues.fileSize)].compactMap(\.self)
        }

        // List the root first, so a missing permission is an error instead of an empty result.
        _ = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        guard let files = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants, .producesRelativePathURLs])
        else { return [] }

        var clips: [FoundClip] = []
        while let file = files.nextObject() as? URL {
            try Task.checkCancellation()
            guard ClipName(filename: file.lastPathComponent) != nil,
                  let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true,
                  let found = clip(at: file, path: file.relativePath, rootID: rootID, size: values.fileSize)
            else { continue }
            clips.append(found)
        }
        return clips
    }

    private static func clip(at url: URL, path: String, rootID: UUID, size: Int?) -> FoundClip? {
        guard let name = ClipName(filename: url.lastPathComponent) else { return nil }
        return FoundClip(
            location: ClipLocation(rootID: rootID, path: path), camera: name.camera,
            start: name.start, utcOffset: name.utcOffset, fileSize: Int64(size ?? 0))
    }
}
