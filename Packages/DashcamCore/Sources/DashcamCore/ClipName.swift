import Foundation
import Synchronization

/// The information a dashcam encodes in a clip's filename.
///
/// There is no standard, so this looks for a date and time anywhere in the name, then for a camera marker
/// around it. `ClipNameTests` lists the conventions this is known to read.
public struct ClipName: Hashable, Sendable {
    /// Nil when the name doesn't say. The folder might.
    public let camera: Camera?
    /// In UTC if the name includes it. Otherwise the camera's own clock, stored as if it were UTC.
    public let start: Date
    /// Seconds to add to `start` to get the camera's local time.
    public let utcOffset: Int
    /// Recorded while parked, often as a time-lapse.
    public let isParking: Bool

    /// - Parameter modified: The file's date. Settles names like `100926`, where the order of day, month and
    ///   year is unclear.
    public init?(filename: String, modified: Date? = nil) {
        guard !filename.hasPrefix("."), let dot = filename.lastIndex(of: ".") else { return nil }
        let stem = filename[..<dot]
        guard let stamp = Self.utcAndLocalStamp(in: stem) ?? Self.stamp(in: stem, near: modified) else { return nil }
        let prefix = stem[..<stamp.range.lowerBound]
        let suffix = stem[stamp.range.upperBound...]
        start = stamp.start
        utcOffset = stamp.utcOffset
        camera = Camera(before: prefix, after: suffix)
        isParking = Self.isParking(folder: String(prefix)) || prefix.uppercased() == "PA"
            || suffix.uppercased().contains(/^_P[FRI]?[A-Z]?$|\dP[FRIT]?$/)
    }

    /// Whether a folder's name says it holds clips recorded while parked.
    public static func isParking(folder: String) -> Bool {
        folder.lowercased().contains(/park(?:ing|ed)?(?![a-z])|time[ _\-]?lapse/)
    }

    /// Whether a name has the pair of timestamps that only Miofive is known to use.
    static func isMiofive(_ filename: String) -> Bool {
        if let known = miofiveNames.withLock({ $0[filename] }) { return known }
        let isMiofive = utcAndLocalStamp(in: filename[...]) != nil
        miofiveNames.withLock { $0[filename] = isMiofive }
        return isMiofive
    }

    /// Every render plan asks about every clip, and dragging a control makes many plans a second. Reading the names
    /// again each time took most of that.
    private static let miofiveNames = Mutex<[String: Bool]>([:])

    // MARK: Timestamps

    private struct Stamp {
        let range: Range<Substring.Index>
        let start: Date
        var utcOffset = 0
    }

    /// UTC as MMDDYY_HHMMSS, then the same instant on the camera's clock as YYMMDD_HHMMSS.
    ///
    /// Example: `121826_155741_261218_115741_013812A.MP4`. The number after them is a file counter, which
    /// differs between the clips of one pair. Verified against the time burned into real footage.
    private static func utcAndLocalStamp(in stem: Substring) -> Stamp? {
        guard let match = stem.prefixMatch(
            of: /(\d{2})(\d{2})(\d{2})_(\d{2})(\d{2})(\d{2})_(\d{2})(\d{2})(\d{2})_(\d{2})(\d{2})(\d{2})(?!\d)/),
            let utc = date([match.3, match.1, match.2, match.4, match.5, match.6]),
            let local = date([match.7, match.8, match.9, match.10, match.11, match.12])
        else { return nil }
        let offset = Int(local.timeIntervalSince(utc))
        guard (-12 * 3600...14 * 3600).contains(offset) else { return nil }
        return Stamp(range: match.range, start: utc, utcOffset: offset)
    }

    /// The first date and time in the name. Tries four-digit years first, because they're the least ambiguous.
    private static func stamp(in stem: Substring, near modified: Date?) -> Stamp? {
        func first(_ read: (Substring) -> (end: Substring.Index, dates: [Date?])?) -> Stamp? {
            var previous: Character?
            for index in stem.indices {
                defer { previous = stem[index] }
                // Starting partway through a longer number would find dates in counters.
                guard stem[index].isNumber, previous?.isNumber != true, let found = read(stem[index...]) else { continue }
                let dates = found.dates.compactMap(\.self)
                let nearest = modified.flatMap { modified in
                    dates.min { abs($0.timeIntervalSince(modified)) < abs($1.timeIntervalSince(modified)) }
                }
                if let date = nearest ?? dates.first { return Stamp(range: index..<found.end, start: date) }
            }
            return nil
        }

        return first { text in
            // 2026_1204_165445, 20230115143022, 2023-01-15_14-30-22, 2023-01-15 at 14.30.22
            text.prefixMatch(of: /(20\d\d)[-_. ]?(\d\d)[-_. ]?(\d\d)(?: at |[-_. T]{0,3})(\d\d)[-_.: ]?(\d\d)[-_.: ]?(\d\d)(?:\d{3})?(?!\d)/)
                .map { ($0.range.upperBound, [date([$0.1, $0.2, $0.3, $0.4, $0.5, $0.6])]) }
        } ?? first { text in
            // 01152023_143022 or 15012023_143022
            text.prefixMatch(of: /(\d\d)(\d\d)(20\d\d)[-_ ]?(\d\d)(\d\d)(\d\d)(?!\d)/).map {
                ($0.range.upperBound, [
                    date([$0.3, $0.1, $0.2, $0.4, $0.5, $0.6]), date([$0.3, $0.2, $0.1, $0.4, $0.5, $0.6]),
                ])
            }
        } ?? first { text in
            // 230115_143022, or with the month or day first
            text.prefixMatch(of: /(\d\d)(\d\d)(\d\d)[-_ ]?(\d\d)(\d\d)(\d\d)(?!\d)/).map {
                ($0.range.upperBound, [
                    date([$0.1, $0.2, $0.3, $0.4, $0.5, $0.6]), date([$0.3, $0.1, $0.2, $0.4, $0.5, $0.6]),
                    date([$0.3, $0.2, $0.1, $0.4, $0.5, $0.6]),
                ])
            }
        }
    }

    /// Takes year, month, day, hour, minute and second. Returns nil if there's no such time.
    private static func date(_ fields: [Substring]) -> Date? {
        let values = fields.compactMap { Int($0) }
        guard values.count == 6 else { return nil }
        let components = DateComponents(
            year: values[0] < 100 ? 2000 + values[0] : values[0], month: values[1], day: values[2],
            hour: values[3], minute: values[4], second: values[5])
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
