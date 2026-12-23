import CoreGraphics
import Foundation

/// Undoes the way a wide lens bends straight lines, throughout the video.
public struct Straightening: Codable, Hashable, Sendable {
    public var isOn = false
    /// From 0, which changes nothing, to 1, which makes straight lines straight. Less keeps more of the sides,
    /// and stretches what's near them less.
    public var strength = 1.0

    public init() {}
}

// Lets edits saved before this existed still open.
extension KeyedDecodingContainer {
    func decode(_ type: Straightening.Type, forKey key: Key) throws -> Straightening {
        try decodeIfPresent(type, forKey: key) ?? Straightening()
    }
}

/// How a lens bends its picture. Distances are from the middle, in halves of the picture's width.
///
/// This treats the lens as an ideal fisheye, where distance from the middle is proportional to the angle.
public struct Lens: Hashable, Sendable {
    /// Half the angle the picture's width covers, in radians.
    public let halfAngle: Double

    public init(degreesAcross: Double) {
        halfAngle = degreesAcross / 2 * .pi / 180
    }

    /// Nil if the lens is unknown. A wrong guess would bend lines the other way.
    ///
    /// Fitted to the long edges in frames from many Miofive S1 clips. A is the front camera and B the rear.
    static func known(for camera: Camera, filename: String) -> Lens? {
        guard ClipName.isMiofive(filename) else { return nil }
        return switch camera {
        case .a: Lens(degreesAcross: 122)
        case .b: Lens(degreesAcross: 97)
        default: nil
        }
    }

    /// Correcting a narrower lens is the same as partly correcting this one.
    func scaled(by strength: Double) -> Lens? {
        let strength = min(max(strength, 0), 1)
        return strength < 0.01 ? nil : Lens(degreesAcross: halfAngle * 2 * 180 / .pi * strength)
    }

    /// Where something ends up once straightened. The middle keeps its size.
    public func straightened(_ distance: Double) -> Double {
        // Nothing further out could be shown on a flat picture.
        tan(min(distance * halfAngle, 1.5)) / halfAngle
    }

    public func straightened(_ point: CGPoint) -> CGPoint {
        let distance = hypot(point.x, point.y)
        guard distance > 0 else { return point }
        let scale = straightened(distance) / distance
        return CGPoint(x: point.x * scale, y: point.y * scale)
    }

    /// The largest rectangle of a straightened picture, with the same shape as `area`, that only shows what
    /// was inside `area`. Nil if there's no room, which takes an area far from the middle.
    public func largestWindow(in area: CGRect) -> CGRect? {
        let farthest = hypot(max(abs(area.minX), abs(area.maxX)), max(abs(area.minY), abs(area.maxY)))
        let mostStretch = straightened(farthest) / farthest
        // Straight edges bow outwards in the original. Where an edge is beyond the middle, its nearest point to the
        // middle is the limit. An edge that stops short of the middle has to clear its corners instead.
        func limit(_ edge: Double, isOutward: Bool) -> Double {
            isOutward ? (edge < 0 ? -1 : 1) * straightened(abs(edge)) : edge * mostStretch
        }
        let left = limit(area.minX, isOutward: area.minX <= 0), right = limit(area.maxX, isOutward: area.maxX >= 0)
        let top = limit(area.minY, isOutward: area.minY <= 0), bottom = limit(area.maxY, isOutward: area.maxY >= 0)
        guard right > left, bottom > top else { return nil }
        let scale = min((right - left) / area.width, (bottom - top) / area.height)
        let size = CGSize(width: area.width * scale, height: area.height * scale)
        // Stay as close to the middle as fits, where the picture is sharpest.
        return CGRect(
            origin: CGPoint(
                x: min(max(-size.width / 2, left), right - size.width),
                y: min(max(-size.height / 2, top), bottom - size.height)),
            size: size)
    }
}
