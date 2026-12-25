import Foundation
import RunnerKit
import Testing

@Suite("The times below a chart")
struct TimeAxisTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
    }

    @Test("a day shows round hours, and none at the cut off edge")
    func day() {
        let marks = TimeAxis.marks(from: at(22, 3, 35), to: at(23, 3, 35), atMost: 8, calendar: calendar)
        #expect(marks == [at(22, 6), at(22, 9), at(22, 12), at(22, 15), at(22, 18), at(22, 21), at(23, 0)])
    }

    @Test("a week and a month show whole days")
    func days() {
        #expect(TimeAxis.marks(from: at(16, 3, 35), to: at(23, 3, 35), atMost: 8, calendar: calendar) == (17...22).map { at($0, 0) })
        #expect(TimeAxis.marks(from: at(1, 0), to: at(31, 0), atMost: 8, calendar: calendar) == stride(from: 1, to: 29, by: 4).map { at($0, 0) })
    }

    @Test("a short job shows seconds")
    func seconds() {
        #expect(TimeAxis.marks(from: at(23, 3, 32, 46), to: at(23, 3, 32, 58), atMost: 4, calendar: calendar) == [at(23, 3, 32, 50), at(23, 3, 32, 55)])
    }

    @Test("nothing to show gives no marks")
    func empty() {
        #expect(TimeAxis.marks(from: at(23, 1), to: at(23, 1), atMost: 8, calendar: calendar).isEmpty)
    }
}
