import Foundation
import RunnerWire

extension Date {
    private static func style(_ timeZone: TimeZone, _ locale: Locale) -> FormatStyle {
        FormatStyle(locale: locale, calendar: Calendar(identifier: .gregorian), timeZone: timeZone)
    }

    /// "3 January" or "January 3", and with the year "3 January 2027".
    func day(in timeZone: TimeZone, withYear: Bool = false, _ locale: Locale = .ofTexts) -> String {
        let style = Self.style(timeZone, locale).day().month(.wide)
        return formatted(withYear ? style.year() : style)
    }

    /// "08:05" or "8:05 AM"
    func time(in timeZone: TimeZone, _ locale: Locale = .ofTexts) -> String {
        formatted(Self.style(timeZone, locale).hour().minute())
    }

    /// The time, and the day when it is another one than `now`.
    func time(seenFrom now: Date, in timeZone: TimeZone, _ locale: Locale = .ofTexts) -> String {
        let (day, time) = (day(in: timeZone, locale), time(in: timeZone, locale))
        return day == now.day(in: timeZone, locale) ? time : "\(day), \(time)"
    }
}
