import Foundation
import RunnerKit
import RunnerWire
import Testing

@Suite struct PauseWordsTests {
    private var calendar: Calendar { Calendar.current }
    /// Friday, 15 January 2027, in the time zone of this Mac.
    private func friday(_ hour: Int, _ minute: Int = 0, plus days: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 1, day: 15 + days, hour: hour, minute: minute))!
    }

    @Test func aMomentNamesItsDayWhenItIsNotToday() {
        let now = friday(12)
        #expect(Format.moment(friday(15), now: now) == Format.time(friday(15)))
        #expect(Format.moment(friday(8, plus: 1), now: now).hasPrefix("tomorrow, "))
        #expect(Format.moment(friday(8, plus: 3), now: now).hasPrefix("Monday, "))
        #expect(Format.moment(friday(8, plus: 7), now: now).contains("Jan"))
    }

    @Test func theMorningIsTheNextOneThatIsNotNear() {
        #expect(PauseLength.morning.end(from: friday(22)) == friday(8, plus: 1))
        #expect(PauseLength.morning.end(from: friday(5)) == friday(8))
        #expect(PauseLength.morning.end(from: friday(7, 30)) == friday(8, plus: 1))
        #expect(PauseLength.morning.title(at: friday(22)).hasPrefix("Until Tomorrow, "))
        #expect(PauseLength.open.end(from: friday(22)) == nil)
    }

    @Test func aPauseSaysWhoWaitsAndUntilWhen() {
        let now = friday(12), end = friday(15), three = Format.time(friday(15))
        #expect(Pause(cause: .button, until: end).state(at: now) == "Paused until \(three)")
        #expect(Pause(cause: .button).state(at: now) == "Paused")
        #expect(Pause(cause: .button).title == "New jobs wait" && Pause(cause: .button, only: "e2e").title == "Some jobs wait")
        #expect(Pause(cause: .button, waiting: 1).title == "1 job waits in line")
        #expect(Pause(cause: .button).detail(isNextToState: true, at: now) == "No job starts until you resume.")
        #expect(Pause(cause: .button, until: end).detail(isNextToState: true, at: now) == "No job starts until the pause ends.")
        #expect(Pause(cause: .hours, until: end).detail(isNextToState: false, at: now) == "No job starts until \(three). These are your pause hours.")
        #expect(
            Pause(cause: .button, until: end, only: "e2e", waiting: 3, behind: 2).detail(isNextToState: false, at: now)
                == "Jobs that match “e2e” wait until \(three), all others start. 2 wait only because they have the same label as a match.")
    }

    @Test func theHoursReadLikeASentence() {
        func time(_ hour: Int) -> String { PauseHours.time(hour * 60) }
        #expect(PauseHours().words == "Mon to Fri, \(time(9)) to \(time(18))")
        #expect(PauseHours(days: [.sunday, .saturday], start: 0, end: 0).words == "Sat, Sun, all day")
        #expect(PauseHours(days: Set(Weekday.allCases), start: 22 * 60, end: 6 * 60).words == "every day, \(time(22)) to \(time(6)) the next day")
        #expect(PauseHours(days: [.monday, .tuesday, .friday]).words.hasPrefix("Mon, Tue, Fri, "))
    }

    @Test func theDaysFollowTheCalendarOfTheUser() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 1
        #expect(Weekday.inOrder(calendar).first == .sunday && Weekday.inOrder(calendar).last == .saturday)
        calendar.firstWeekday = 2
        #expect(Weekday.inOrder(calendar) == Weekday.allCases)
        #expect(Weekday.sunday.fullName == "Sunday" && Weekday.monday.shortName == "Mon")
    }
}
