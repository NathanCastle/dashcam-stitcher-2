import Foundation

/// A rectangle inside a picture, as fractions of its size.
public struct Region: Codable, Hashable, Sendable {
    public private(set) var x: Double
    public private(set) var y: Double
    public private(set) var width: Double
    public private(set) var height: Double

    public static let minimumSize = 0.03

    /// Values are clamped so the region always stays inside the picture.
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.width = min(max(width, Self.minimumSize), 1)
        self.height = min(max(height, Self.minimumSize), 1)
        self.x = min(max(x, 0), 1 - self.width)
        self.y = min(max(y, 0), 1 - self.height)
    }

    public func moved(x dx: Double, y dy: Double) -> Region {
        Region(x: x + dx, y: y + dy, width: width, height: height)
    }

    /// Moves one corner, keeping the opposite one still.
    public func resized(left: Bool, top: Bool, x dx: Double, y dy: Double) -> Region {
        func edges(_ low: Double, _ size: Double, movesLow: Bool, by change: Double) -> (Double, Double) {
            let high = low + size
            return movesLow
                ? (min(max(low + change, 0), high - Self.minimumSize), high)
                : (low, max(min(high + change, 1), low + Self.minimumSize))
        }
        let (minX, maxX) = edges(x, width, movesLow: left, by: dx)
        let (minY, maxY) = edges(y, height, movesLow: top, by: dy)
        return Region(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

/// Something drawn over the finished picture for the length of a segment.
public struct Annotation: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: Codable, Hashable, Sendable {
        case blur
        /// A solid black rectangle.
        case block
        /// As large as fits in the region.
        case text(String)
    }

    public let id: UUID
    public var kind: Kind
    public var region: Region

    public init(id: UUID = UUID(), kind: Kind, region: Region) {
        self.id = id
        self.kind = kind
        self.region = region
    }
}

/// Blurs the time, place and logo that the dashcam burns into its footage, throughout the video.
///
/// Regions are fractions of each camera's own picture, so the blur follows that picture into the mini view.
public struct StampBlur: Codable, Hashable, Sendable {
    public var isOn = false
    /// Regions the user has adjusted. Other cameras use the usual place for their footage.
    public var adjusted: [Camera: Region] = [:]

    public init() {}

    public func region(for camera: Camera, filename: String) -> Region {
        adjusted[camera] ?? Self.usualRegion(for: camera, filename: filename)
    }

    /// Measured on 4K Miofive S1 footage, with room for a three-digit speed and longitude. The two cameras
    /// draw their stamps at different sizes, and only A includes the location.
    static func usualRegion(for camera: Camera, filename: String) -> Region {
        func pixels(_ left: Double, _ top: Double, _ right: Double, _ bottom: Double) -> Region {
            Region(x: left / 3840, y: top / 2160, width: (right - left) / 3840, height: (bottom - top) / 2160)
        }
        if ClipName.isMiofive(filename) {
            return camera == .a ? pixels(36, 1860, 2360, 2154) : pixels(16, 1900, 1180, 2154)
        }
        // Most other dashcams put everything on one line along the bottom.
        return Region(x: 0, y: 0.92, width: 1, height: 0.08)
    }
}

// Lets edits saved before these existed still open.
extension KeyedDecodingContainer {
    func decode(_ type: [Annotation].Type, forKey key: Key) throws -> [Annotation] {
        try decodeIfPresent(type, forKey: key) ?? []
    }

    func decode(_ type: StampBlur.Type, forKey key: Key) throws -> StampBlur {
        try decodeIfPresent(type, forKey: key) ?? StampBlur()
    }
}
