import Foundation

/// The information a dashcam encodes in a clip's filename.
///
/// Example: `121826_155741_261218_115741_013812A.MP4`
/// 1. `121826_155741`: UTC start, as MMDDYY_HHMMSS
/// 2. `261218_115741`: the same instant on the camera's own clock, as YYMMDD_HHMMSS
/// 3. `013812`: a file counter, which differs between the A and B clips of one pair
/// 4. `A`: the camera
///
/// The field order was verified against the time burned into real footage.
public struct ClipName: Hashable, Sendable {
    public let camera: Camera
    public let start: Date
    /// Seconds to add to UTC to get the camera's local time.
    public let utcOffset: Int

    public init?(filename: String) {
        let pattern = /(\d{2})(\d{2})(\d{2})_(\d{6})_(\d{2})(\d{2})(\d{2})_(\d{6})_\d+([AB])\.(?:MP4|MOV)/.ignoresCase()
        guard let match = filename.wholeMatch(of: pattern),
              let camera = Camera(rawValue: match.9.uppercased()),
              let utc = Self.date(year: match.3, month: match.1, day: match.2, time: match.4),
              let local = Self.date(year: match.5, month: match.6, day: match.7, time: match.8)
        else { return nil }

        let offset = Int(local.timeIntervalSince(utc))
        guard (-12 * 3600...14 * 3600).contains(offset) else { return nil }

        self.camera = camera
        self.start = utc
        self.utcOffset = offset
    }

    private static func date(year: Substring, month: Substring, day: Substring, time: Substring) -> Date? {
        let digits = Array(time)
        guard let year = Int(year), let month = Int(month), let day = Int(day),
              let hour = Int(String(digits[0...1])), let minute = Int(String(digits[2...3])),
              let second = Int(String(digits[4...5]))
        else { return nil }
        let components = DateComponents(
            year: 2000 + year, month: month, day: day, hour: hour, minute: minute, second: second)
        guard components.isValidDate(in: .utc) else { return nil }
        return Calendar.utc.date(from: components)
    }
}

extension Calendar {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()
}
