import Foundation
import RunnerWire

/// What the user chose with the button. It goes before the pause hours.
enum PauseChoice: Codable, Sendable, Equatable {
    /// `everything` also holds the jobs that the pattern does not pick.
    case paused(until: Date?, everything: Bool)
    /// Jobs start although the pause hours are not over.
    case running(until: Date)
}

/// The jobs that wait at some moment, and until when.
struct Hold: Sendable, Equatable {
    var cause: Pause.Cause
    /// Nil until someone resumes.
    var until: Date?
    /// Empty for all jobs.
    var pattern: String
}

/// The button and the pause hours together.
struct PausePlan: Codable, Sendable, Equatable {
    var choice: PauseChoice?
    var rule = PauseRule()

    /// Nil when jobs start.
    func hold(at now: Date, _ timeZone: TimeZone) -> Hold? {
        switch choice {
        case .paused(nil, let everything):
            return Hold(cause: .button, pattern: everything ? "" : rule.pattern)
        case .paused(let end?, let everything) where end > now:
            let pattern = everything ? "" : rule.pattern
            // Without a gap, the hours go on where the button ends.
            let hoursEnd = pattern == rule.pattern ? self.hoursEnd(at: end, timeZone) : nil
            return Hold(cause: .button, until: hoursEnd ?? end, pattern: pattern)
        case .running(let end) where end > now:
            return nil
        case .paused, .running, nil:
            return hoursEnd(at: now, timeZone).map { Hold(cause: .hours, until: $0, pattern: rule.pattern) }
        }
    }

    /// The plan after a click on Resume.
    func resumed(at now: Date, _ timeZone: TimeZone) -> PausePlan {
        PausePlan(choice: hoursEnd(at: now, timeZone).map { .running(until: $0) }, rule: rule)
    }

    /// When the pause hours are over that hold now. Nil outside of them.
    private func hoursEnd(at now: Date, _ timeZone: TimeZone) -> Date? {
        rule.usesHours ? rule.hours.span(around: now, timeZone)?.end : nil
    }
}

extension PauseHours {
    static let minutesOfADay = 24 * 60

    /// The longest time without a gap that has `now` in it.
    func span(around now: Date, _ timeZone: TimeZone) -> DateInterval? {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        var span: DateInterval?
        // Eight days each way, because hours that touch can fill a week.
        for offset in -8...8 {
            let day = calendar.date(byAdding: .day, value: offset, to: today)!
            guard let next = interval(from: day, calendar) else { continue }
            if let last = span, next.start <= last.end {
                span = DateInterval(start: last.start, end: max(last.end, next.end))
            } else if let last = span, now < last.end {
                break
            } else {
                span = next
            }
        }
        return span.flatMap { $0.start <= now && now < $0.end ? $0 : nil }
    }

    /// The hours that start on a day. Nil when it has none.
    private func interval(from day: Date, _ calendar: Calendar) -> DateInterval? {
        guard Weekday(date: day, calendar).map(days.contains) == true else { return nil }
        // A time that the clock change skips is that much later.
        func time(_ minutes: Int, on day: Date) -> Date {
            var parts = calendar.dateComponents([.era, .year, .month, .day], from: day)
            (parts.hour, parts.minute) = (minutes / 60, minutes % 60)
            return calendar.date(from: parts)!
        }
        let begin = time(start, on: day)
        let isOvernight = end <= start
        let end = time(end, on: isOvernight ? calendar.date(byAdding: .day, value: 1, to: day)! : day)
        return DateInterval(start: begin, end: max(begin, end))
    }
}

extension Weekday {
    /// Sunday has the number 1 in a calendar, whatever its first weekday is.
    fileprivate init?(date: Date, _ calendar: Calendar) {
        self.init(rawValue: (calendar.component(.weekday, from: date) + 5) % 7 + 1)
    }
}
