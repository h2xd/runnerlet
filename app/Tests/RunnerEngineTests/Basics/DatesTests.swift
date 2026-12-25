import Foundation
import Testing

@testable import RunnerEngine
@testable import RunnerWire

@Suite struct DatesTests {
    /// 3 January 2027, 18:05 in London.
    private let evening = Date(timeIntervalSince1970: 1_798_999_500)

    /// What the settings of a Mac give, for example English with Germany as
    /// its region.
    @Test(arguments: [
        ("en_US", "January 3", "January 3, 2027", "6:05\u{202F}PM"), ("en_US@rg=dezzzz", "January 3", "January 3, 2027", "18:05"),
        ("en_GB", "3 January", "3 January 2027", "18:05"), ("en_DE", "3 January", "3 January 2027", "18:05"),
        ("en_GB@rg=atzzzz", "3 January", "3 January 2027", "18:05"),
        ("de_DE", "3 January", "3 January 2027", "18:05"), ("fr_FR", "3 January", "3 January 2027", "18:05"),
        ("es_US", "January 3", "January 3, 2027", "6:05\u{202F}PM"),
    ])
    func datesReadLikeEverywhereOnThisMac(settings: String, day: String, withYear: String, time: String) {
        let locale = Locale.english(for: Locale(identifier: settings))
        #expect(evening.day(in: .gmt, locale) == day)
        #expect(evening.day(in: .gmt, withYear: true, locale) == withYear)
        #expect(evening.time(in: .gmt, locale) == time)
        #expect(evening.time(seenFrom: evening + .hours(1), in: .gmt, locale) == time)
        #expect(evening.time(seenFrom: evening + .days(1), in: .gmt, locale) == "\(day), \(time)")
    }
}
