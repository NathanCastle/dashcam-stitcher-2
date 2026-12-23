import DashcamCore
import Foundation

/// The speed a dashcam's GPS recorded alongside a clip, about once a second.
///
/// Miofive cameras list it in a `gps ` box inside `moov`: a header, a count, then the offset and size of each
/// record. A record starts with `freeGPS ` and holds text such as `$GPSDATA,20261213,193156,N,…,2.2,…`.
struct SpeedLog: Hashable, Sendable {
    /// Metres per second.
    let speeds: [Double]

    init(speeds: [Double]) { self.speeds = speeds }

    /// Nil when the file has no GPS log in this format.
    init?(url: URL) {
        guard let file = try? FileHandle(forReadingFrom: url), let size = try? file.seekToEnd() else { return nil }
        defer { try? file.close() }
        func read(_ offset: UInt64, _ count: Int) -> Data? {
            guard (try? file.seek(toOffset: offset)) != nil, let data = try? file.read(upToCount: count),
                  data.count == count else { return nil }
            return data
        }
        /// Finds a box's contents within a range of the file.
        func box(_ name: String, in range: Range<UInt64>) -> Range<UInt64>? {
            var position = range.lowerBound
            while position + 8 <= range.upperBound, let header = read(position, 8) {
                var length = UInt64(header.number(at: 0)), start: UInt64 = 8
                if length == 1, let long = read(position + 8, 8) {
                    length = UInt64(long.number(at: 0)) << 32 | UInt64(long.number(at: 4))
                    start = 16
                } else if length == 0 {
                    length = range.upperBound - position
                }
                guard length >= start, length <= range.upperBound - position else { return nil }
                if header.suffix(4) == Data(name.utf8) { return position + start..<position + length }
                position += length
            }
            return nil
        }
        guard let movie = box("moov", in: 0..<size), let list = box("gps ", in: movie),
              list.count >= 8, let header = read(list.lowerBound, 8) else { return nil }
        let count = min(Int(header.number(at: 4)), (list.count - 8) / 8)
        guard count > 0, let entries = read(list.lowerBound + 8, count * 8) else { return nil }
        speeds = (0..<count).compactMap { index in
            read(UInt64(entries.number(at: index * 8)), 256).flatMap(Self.speed)
        }
        // One second each only holds when every record could be read.
        guard speeds.count == count else { return nil }
    }

    /// The speed at a time from the clip's start.
    func speed(at time: Double) -> Double? {
        speeds.isEmpty ? nil : speeds[min(max(Int(time), 0), speeds.count - 1)]
    }

    static func speed(in record: Data) -> Double? {
        guard record.dropFirst(4).starts(with: Data("freeGPS ".utf8)),
              let start = record.range(of: Data("$GPSDATA,".utf8)),
              let end = record.range(of: Data(",GPSEND".utf8)), start.upperBound < end.lowerBound else { return nil }
        let fields = String(decoding: record[start.upperBound..<end.lowerBound], as: UTF8.self)
            .split(separator: ",", omittingEmptySubsequences: false)
        // Date, time, latitude and its half, longitude and its half, then knots.
        guard fields.count >= 7, let knots = Double(fields[6]), knots.isFinite else { return nil }
        return knots * 0.514444
    }
}

private extension Data {
    /// A big-endian 32-bit number.
    func number(at offset: Int) -> UInt32 {
        self[startIndex + offset..<startIndex + offset + 4].reduce(0) { $0 << 8 | UInt32($1) }
    }
}
