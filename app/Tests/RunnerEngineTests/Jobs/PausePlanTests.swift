import Foundation
import RunnerWire
import Testing

@testable import RunnerEngine

private let berlin = TimeZone(identifier: "Europe/Berlin")!

/// A time in Berlin, like "2027-01-15 08:00". That day is a Friday.
private func time(_ text: String) -> Date {
    let style = Date.VerbatimFormatStyle(
        format: "\(year: .padded(4))-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
        timeZone: berlin, calendar: Calendar(identifier: .gregorian))
    return try! Date(text, strategy: style.parseStrategy)
}

@Suite struct PauseHoursTests {
    @Test(arguments: [
        ("2027-01-15 08:59", nil), ("2027-01-15 09:00", "2027-01-15 18:00"), ("2027-01-15 17:59", "2027-01-15 18:00"),
        ("2027-01-15 18:00", nil), ("2027-01-16 12:00", nil),
    ])
    func holdOnTheirDaysOnly(now: String, end: String?) {
        #expect(PauseHours().span(around: time(now), berlin)?.end == end.map(time))
    }

    @Test(arguments: [
        ("2027-01-15 21:59", nil), ("2027-01-15 22:00", "2027-01-16 06:00"), ("2027-01-16 05:59", "2027-01-16 06:00"),
        ("2027-01-15 05:00", nil), ("2027-01-16 23:00", nil),
    ])
    func goPastMidnight(now: String, end: String?) {
        let hours = PauseHours(days: [.friday], start: 22 * 60, end: 6 * 60)
        #expect(hours.span(around: time(now), berlin)?.end == end.map(time))
    }

    @Test func daysWithoutAGapAreOneSpan() {
        let hours = PauseHours(days: [.friday, .saturday, .sunday], start: 0, end: 0)
        let span = DateInterval(start: time("2027-01-15 00:00"), end: time("2027-01-18 00:00"))
        for now in ["2027-01-15 00:00", "2027-01-16 12:00", "2027-01-17 23:59"] { #expect(hours.span(around: time(now), berlin) == span) }
        #expect(hours.span(around: time("2027-01-18 00:00"), berlin) == nil)
    }

    /// On 28 March 2027 the clock jumps from 2 to 3.
    @Test func theClockChangeMovesNoHour() {
        let hours = PauseHours(days: [.saturday], start: 22 * 60, end: 6 * 60)
        #expect(hours.span(around: time("2027-03-28 04:00"), berlin)?.end == time("2027-03-28 06:00"))
    }

    /// In Nuuk the clock jumps from 23 to 0 that night, and in Troll from 1 to 3.
    @Test(arguments: [
        ("America/Nuuk", 23 * 60, 7 * 60, "2027-03-28T01:00:00Z", "2027-03-28T08:00:00Z"),
        ("America/Nuuk", 23 * 60 + 30, 7 * 60, "2027-03-28T01:30:00Z", "2027-03-28T08:00:00Z"),
        ("Antarctica/Troll", 90, 190, "2027-03-28T01:30:00Z", nil),
    ])
    func aTimeThatTheClockSkipsComesLater(zone: String, start: Int, end: Int, from: String, to: String?) throws {
        let hours = PauseHours(days: Set(Weekday.allCases), start: start, end: end)
        let (zone, from) = (try #require(TimeZone(identifier: zone)), try Date(from, strategy: .iso8601))
        #expect(hours.span(around: from - 1, zone) == nil)
        #expect(hours.span(around: from, zone)?.end == (try to.map { try Date($0, strategy: .iso8601) }))
    }
}

@Suite struct PausePlanTests {
    private let noon = time("2027-01-15 12:00")
    private let work = PauseRule(usesHours: true, hours: PauseHours(), pattern: "e2e")

    private func hold(_ choice: PauseChoice?, _ rule: PauseRule = PauseRule(), at now: Date) -> Hold? {
        PausePlan(choice: choice, rule: rule).hold(at: now, berlin)
    }

    @Test func theButtonHoldsUntilItsEnd() {
        let end = time("2027-01-15 13:00")
        #expect(hold(nil, at: noon) == nil)
        #expect(hold(.paused(until: nil, everything: false), at: noon) == Hold(cause: .button, pattern: ""))
        #expect(hold(.paused(until: end, everything: false), at: noon) == Hold(cause: .button, until: end, pattern: ""))
        #expect(hold(.paused(until: end, everything: false), at: end) == nil)
    }

    @Test func aPatternWithoutHoursOnlyWorksWithTheButton() {
        let rule = PauseRule(pattern: "e2e")
        #expect(hold(nil, rule, at: noon) == nil)
        #expect(hold(.paused(until: nil, everything: false), rule, at: noon)?.pattern == "e2e")
        #expect(hold(.paused(until: nil, everything: true), rule, at: noon)?.pattern == "")
    }

    @Test func theHoursGoOnWhereTheButtonEnds() {
        let (early, late) = (time("2027-01-15 08:00"), time("2027-01-15 10:00"))
        let evening = time("2027-01-15 18:00")
        #expect(hold(.paused(until: late, everything: false), work, at: early) == Hold(cause: .button, until: evening, pattern: "e2e"))
        // All jobs wait until 10, and after that only some of them.
        #expect(hold(.paused(until: late, everything: true), work, at: early) == Hold(cause: .button, until: late, pattern: ""))
        #expect(hold(.paused(until: late, everything: true), work, at: late) == Hold(cause: .hours, until: evening, pattern: "e2e"))
    }

    @Test func whoResumesDuringTheHoursIsLeftAloneUntilTheirEnd() {
        let plan = PausePlan(choice: .paused(until: nil, everything: true), rule: work).resumed(at: noon, berlin)
        #expect(plan.hold(at: noon, berlin) == nil && plan.hold(at: time("2027-01-15 17:59"), berlin) == nil)
        #expect(plan.hold(at: time("2027-01-18 09:00"), berlin)?.cause == .hours)
    }

    @Test func whoResumesOutsideTheHoursGetsTheNextOnes() {
        let plan = PausePlan(choice: .paused(until: nil, everything: true), rule: work).resumed(at: time("2027-01-15 08:00"), berlin)
        #expect(plan.hold(at: time("2027-01-15 08:00"), berlin) == nil)
        #expect(plan.hold(at: time("2027-01-15 09:00"), berlin)?.cause == .hours)
    }
}

@Suite struct PauseRuleCheckTests {
    private func refusal(_ rule: PauseRule) -> String? {
        do throws(Invalid) {
            _ = try rule.checked()
            return nil
        } catch {
            return error.sentence
        }
    }

    @Test func aRuleThatCannotWorkIsRefused() {
        let always = PauseHours(days: Set(Weekday.allCases), start: 0, end: 0)
        #expect(refusal(PauseRule(usesHours: true, hours: always))?.hasPrefix("These hours never end.") == true)
        #expect(refusal(PauseRule(usesHours: false, hours: always)) == nil)
        #expect(refusal(PauseRule(hours: PauseHours(end: 24 * 60))) == "The pause hours must be times of a day.")
        #expect(refusal(PauseRule(pattern: "(e2e")) == JobPattern.Flaw.notAnExpression.sentence)
        #expect(refusal(PauseRule(pattern: "^(a+)+$")) == JobPattern.Flaw.tooSlow.sentence)
        #expect(refusal(PauseRule(pattern: String(repeating: "a", count: 201))) == "A pattern may have at most 200 characters.")
    }

    @Test func thePatternIsTrimmed() throws {
        #expect(try PauseRule(pattern: " e2e\n").checked().pattern == "e2e")
        #expect(try PauseRule(pattern: "  ").checked().pattern == "")
    }
}
