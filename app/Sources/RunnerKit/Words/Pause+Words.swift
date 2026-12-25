import Foundation
import RunnerWire

/// The ends that a menu offers for a pause.
public enum PauseLength: CaseIterable, Identifiable, Sendable {
    case halfHour, hour, fourHours, morning, open
    public var id: Self { self }

    /// Nil for a pause without an end.
    public func end(from now: Date = .now, calendar: Calendar = .current) -> Date? {
        switch self {
        case .halfHour: now + 1800
        case .hour: now + 3600
        case .fourHours: now + 4 * 3600
        // Not the one that comes in a few minutes.
        case .morning: calendar.nextDate(after: now + 3600, matching: DateComponents(hour: 8, minute: 0), matchingPolicy: .nextTime)
        case .open: nil
        }
    }

    public func title(at now: Date = .now, calendar: Calendar = .current) -> String {
        switch self {
        case .halfHour: "For 30 Minutes"
        case .hour: "For 1 Hour"
        case .fourHours: "For 4 Hours"
        case .morning: "Until " + end(from: now, calendar: calendar)!.moment(now, calendar).replacing("tomorrow", with: "Tomorrow")
        case .open: "Until I Resume"
        }
    }
}

extension Date {
    fileprivate func moment(_ now: Date, _ calendar: Calendar) -> String { Format.moment(self, now: now, calendar: calendar) }
}

extension Pause {
    /// For a Mac on which nothing runs.
    public func state(at now: Date = .now, calendar: Calendar = .current) -> String {
        until.map { "Paused until \($0.moment(now, calendar))" } ?? "Paused"
    }

    public var title: String {
        switch waiting {
        case 0: only == nil ? "New jobs wait" : "Some jobs wait"
        case 1: "1 job waits in line"
        default: "\(waiting) jobs wait in line"
        }
    }

    /// Without the time when `state` stands next to it.
    public func detail(isNextToState: Bool, at now: Date = .now, calendar: Calendar = .current) -> String {
        let end = until.map { isNextToState ? "the pause ends" : $0.moment(now, calendar) } ?? "you resume"
        var words = only.map { "Jobs that match “\($0)” wait until \(end), all others start." } ?? "No job starts until \(end)."
        if behind == 1 { words += " One waits only because it has the same label as a match." }
        if behind > 1 { words += " \(behind) wait only because they have the same label as a match." }
        return cause == .hours ? words + " These are your pause hours." : words
    }
}

extension PauseHours {
    /// "9:00 AM"
    public static func time(_ minutes: Int, calendar: Calendar = .current) -> String {
        Format.time(date(ofMinutes: minutes, calendar))
    }

    /// Today at that time, for a control that wants a date.
    public static func date(ofMinutes minutes: Int, _ calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
    }

    public static func minutes(of date: Date, _ calendar: Calendar = .current) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }

    /// "Mon to Fri, 9:00 AM to 6:00 PM"
    public var words: String {
        let times = start == end ? "all day" : "\(Self.time(start)) to \(Self.time(end))\(end < start ? " the next day" : "")"
        return "\(dayWords), \(times)"
    }

    private var dayWords: String {
        let days = Weekday.allCases.filter(days.contains)
        guard let first = days.first, let last = days.last else { return "no day" }
        if days.count == Weekday.allCases.count { return "every day" }
        if days.count > 2, last.rawValue - first.rawValue == days.count - 1 { return "\(first.shortName) to \(last.shortName)" }
        return days.map(\.shortName).formatted(.list(type: .and, width: .narrow).locale(Format.locale))
    }
}

extension Weekday {
    /// "Mon"
    public var shortName: String { name(\.shortWeekdaySymbols) }
    /// "Monday"
    public var fullName: String { name(\.weekdaySymbols) }

    private func name(_ names: KeyPath<Calendar, [String]>) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Format.locale
        // Sunday comes first in a calendar.
        return calendar[keyPath: names][rawValue % 7]
    }

    /// The days in the order of the user's calendar.
    public static func inOrder(_ calendar: Calendar = .current) -> [Weekday] {
        let first = (calendar.firstWeekday + 5) % 7
        return Array(allCases[first...] + allCases[..<first])
    }
}
