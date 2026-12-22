/// Which of a dashcam's cameras recorded a clip. Cases are in the order the app lists them.
///
/// Some dashcams say where a camera points. Others only use letters, which stay letters here because
/// brands disagree about what they mean.
public enum Camera: String, CaseIterable, Codable, Hashable, Comparable, Sendable {
    /// The only camera, or one the footage doesn't identify.
    case main = "Main"
    case a = "A"
    case b = "B"
    case c = "C"
    case d = "D"
    case front = "Front"
    case rear = "Rear"
    case interior = "Interior"
    case telephoto = "Telephoto"
    case left = "Left"
    case right = "Right"
    case leftPillar = "Left Pillar"
    case rightPillar = "Right Pillar"

    /// Reads well on its own. Use `rawValue` where space is tight.
    public var name: String {
        switch self {
        case .a, .b, .c, .d: "Camera \(rawValue)"
        default: rawValue
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.order < rhs.order }

    /// Position in `allCases`.
    public var order: Int { Self.orders[self] ?? 0 }
    private static let orders = Dictionary(uniqueKeysWithValues: allCases.enumerated().map { ($1, $0) })
}

extension Camera {
    /// Reads the camera from what a filename says around its timestamp.
    init?(before prefix: Substring, after suffix: Substring) {
        if let camera = Self(words: prefix + " " + suffix) { self = camera; return }

        // Ignore what Finder and browsers add to copies: "… 2", "… copy", "… (1)".
        let marker = suffix.replacing(/( copy)?( \(?\d+\)?)?$/, with: "").uppercased()
        // BlackVue: recording type, then direction, then an optional letter for a low-resolution copy.
        if let match = marker.wholeMatch(of: /_[A-Z]([FRI])[A-Z]?/) {
            self.init(letter: match.1)
        // Most others: a letter at the end. Parking clips can add P before it, and Nextbase adds H or L after it.
        } else if let match = marker.firstMatch(of: /(?:^|[\d_\- ])P?([A-DFIR])[HL]?$/) {
            self.init(letter: match.1)
        } else if marker.contains(/\dP?T$/) {
            self = .telephoto
        } else if let match = marker.firstMatch(of: /[_\-]([12])$/) {
            self = match.1 == "1" ? .a : .b
        } else {
            return nil
        }
    }

    /// Reads the camera from the name of a folder that holds one camera's clips, such as `Front` or `DCIMB`.
    public init?(folder: String) {
        if let camera = Self(words: folder[...]) { self = camera; return }
        guard let match = folder.uppercased().wholeMatch(of: /(?:(?:DCIM|CAM|CAMERA|MOVIE|VIDEO|CH)[_\- ]?)?([A-DFIR])/)
        else { return nil }
        self.init(letter: match.1)
    }

    private init?(letter: Substring) {
        switch letter {
        case "F": self = .front
        case "R": self = .rear
        case "I": self = .interior
        default: self.init(rawValue: String(letter))
        }
    }

    private init?(words text: Substring) {
        let words = Set(text.lowercased().split { !$0.isLetter })
        let isPillar = words.contains("pillar")
        if words.contains("left") {
            self = isPillar ? .leftPillar : .left
        } else if words.contains("right") {
            self = isPillar ? .rightPillar : .right
        } else if words.contains("front") {
            self = .front
        } else if !words.isDisjoint(with: ["rear", "back"]) {
            self = .rear
        } else if !words.isDisjoint(with: ["interior", "cabin", "inside", "incabin"]) {
            self = .interior
        } else if words.contains("telephoto") {
            self = .telephoto
        } else {
            return nil
        }
    }
}
