import Foundation

/// Livelier colour and contrast throughout the video.
public struct Enhancement: Codable, Hashable, Sendable {
    public var isOn = false
    /// From 0, which changes nothing, to 1.
    public var strength = 0.6

    public init() {}
}

/// Cleans up noise by comparing neighbouring frames, throughout the video. Only some devices can do it, and the rest
/// leave the picture as it is.
public struct NoiseReduction: Codable, Hashable, Sendable {
    public var isOn = false

    public init() {}
}

// Lets edits saved before these existed still open.
extension KeyedDecodingContainer {
    func decode(_ type: NoiseReduction.Type, forKey key: Key) throws -> NoiseReduction {
        try decodeIfPresent(type, forKey: key) ?? NoiseReduction()
    }

    func decode(_ type: Enhancement.Type, forKey key: Key) throws -> Enhancement {
        try decodeIfPresent(type, forKey: key) ?? Enhancement()
    }
}

/// How dark and bright one camera's footage is, from 0 to 1. Measured over a whole drive, because adjusting to
/// each moment would make the picture pulse.
public struct ColorLevels: Hashable, Sendable {
    /// Almost nothing is darker than this.
    public let black: Double
    public let middle: Double
    /// Almost nothing is brighter than this.
    public let white: Double

    public init(black: Double, middle: Double, white: Double) {
        self.black = black
        self.middle = middle
        self.white = white
    }

    /// Reads the levels from how many pixels have each brightness.
    public init?(histogram: [Int]) {
        let total = histogram.reduce(0, +)
        guard total > 0, histogram.count > 1 else { return nil }
        func brightness(below share: Double) -> Double {
            var seen = 0
            for (index, count) in histogram.enumerated() {
                seen += count
                if Double(seen) >= share * Double(total) { return Double(index) / Double(histogram.count - 1) }
            }
            return 1
        }
        self.init(black: brightness(below: 0.01), middle: brightness(below: 0.5), white: brightness(below: 0.99))
    }
}

/// Turns one colour into another. Works on the values stored in the video, from 0 to 1.
public struct ColorGrade: Hashable, Sendable {
    private let low: Double
    private let high: Double
    private let gamma: Double
    private let contrast: Double
    private let saturation: Double

    public init(levels: ColorLevels, strength: Double) {
        // At night most of the picture is dark on purpose, and deepening it would hide things.
        let day = Self.ramp(levels.middle, from: 0.12, to: 0.32)
        let strength = min(max(strength, 0), 1)
        let amount = strength * (0.3 + 0.7 * day)
        low = min(levels.black, 0.03 + 0.12 * day) * amount
        high = 1 - (1 - max(levels.white, 0.85)) * amount
        // Deeper blacks darken everything, so bring the middle most of the way back.
        let middle = min(max(levels.middle, 0.05), 0.95)
        let moved = min(max((middle - low) / (high - low), 0.01), 0.99)
        gamma = min(max(log(middle - 0.03 * amount) / log(moved), 0.7), 1.1)
        contrast = 0.32 * amount
        saturation = 0.6 * amount
    }

    /// Smoothly goes from 0 to 1 between two values.
    private static func ramp(_ value: Double, from low: Double, to high: Double) -> Double {
        let x = (value - low) / (high - low)
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        return x * x * (3 - 2 * x)
    }

    /// Stretches the range, then adds contrast that eases off towards black and white.
    func tone(_ value: Double) -> Double {
        let x = pow(min(max((value - low) / (high - low), 0), 1), gamma)
        return x - contrast * sin(2 * .pi * x) / (2 * .pi)
    }

    /// Greys stay grey, since boosting them mostly brings out noise. Vivid colours get less than dull ones.
    func colored(_ color: SIMD3<Double>) -> SIMD3<Double> {
        let gain = saturationGain(color.x, color.y, color.z)
        let brightness = Self.brightness(color.x, color.y, color.z)
        return brightness + (color - brightness) * gain
    }

    private static func brightness(_ red: Double, _ green: Double, _ blue: Double) -> Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    /// Takes plain numbers because vectors are several times slower in debug builds, and a table needs 36,000 of these.
    private func saturationGain(_ red: Double, _ green: Double, _ blue: Double) -> Double {
        var most = red, least = red
        if green > most { most = green }
        if blue > most { most = blue }
        if green < least { least = green }
        if blue < least { least = blue }
        guard most > 0, most > least else { return 1 }
        let purity = (most - least) / most
        let share = Self.ramp(purity, from: 0.03, to: 0.25) * (1 - 0.85 * Self.ramp(purity, from: 0.4, to: 0.95))
        let brightness = Self.brightness(red, green, blue)
        // Stop where a channel would run out, which would change the hue.
        var room = Double.infinity
        if most > brightness { room = (1 - brightness) / (most - brightness) }
        if least < brightness {
            let below = brightness / (brightness - least)
            if below < room { room = below }
        }
        if room < 1 { room = 1 }
        let gain = 1 + saturation * share
        return gain < room ? gain : room
    }

    public func apply(to color: SIMD3<Double>) -> SIMD3<Double> {
        colored(SIMD3(tone(color.x), tone(color.y), tone(color.z)))
    }

    /// The result for evenly spaced colours, with red changing fastest, as a red, green, blue and alpha for each.
    public func cube(size: Int) -> [Float] {
        let tones = (0..<size).map { tone(Double($0) / Double(size - 1)) }
        let count = size * size * size * 4
        return [Float](unsafeUninitializedCapacity: count) { cube, initialized in
            var index = 0
            for blue in tones {
                for green in tones {
                    for red in tones {
                        let gain = saturationGain(red, green, blue)
                        let brightness = Self.brightness(red, green, blue)
                        cube[index] = Float(brightness + (red - brightness) * gain)
                        cube[index + 1] = Float(brightness + (green - brightness) * gain)
                        cube[index + 2] = Float(brightness + (blue - brightness) * gain)
                        cube[index + 3] = 1
                        index += 4
                    }
                }
            }
            initialized = count
        }
    }
}

extension Project {
    /// The moments that make up each drive, in recording order.
    public var drives: [[Int]] {
        var drives: [[Int]] = []
        var previousEnd: Date?
        for index in moments.indices.sorted(by: { moments[$0].start < moments[$1].start }) {
            let moment = moments[index]
            if let previousEnd, moment.start.timeIntervalSince(previousEnd) <= FootageLibrary.driveGapTolerance {
                drives[drives.count - 1].append(index)
            } else {
                drives.append([index])
            }
            previousEnd = moment.start.addingTimeInterval(Frames.seconds(moment.frameCount))
        }
        return drives
    }
}
