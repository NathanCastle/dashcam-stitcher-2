import DashcamCore
import Foundation

/// Times read from the camera's own clock are stored as if they were GMT, so they format unchanged.
enum CameraTime {
    static func time(_ date: Date, seconds: Bool = false) -> String {
        var style = Date.FormatStyle(date: .omitted, time: seconds ? .standard : .shortened)
        style.timeZone = .gmt
        return date.formatted(style)
    }

    static func day(_ date: Date) -> String {
        var style = Date.FormatStyle().weekday(.wide).month(.wide).day()
        if Calendar.current.component(.year, from: date) != Calendar.current.component(.year, from: .now) {
            style = style.year()
        }
        style.timeZone = .gmt
        return date.formatted(style)
    }
}

extension FoundMoment {
    var localStart: Date { start.addingTimeInterval(TimeInterval(utcOffset)) }
}

func timecode(_ frames: Int) -> String {
    let seconds = frames / Frames.perSecond
    return Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
}

func roughLength(_ seconds: TimeInterval) -> String {
    Duration.seconds(max(60, seconds)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
}
