import Foundation

/// The round times below a chart, such as every 3 hours. Swift Charts also
/// puts one at the right edge, where its label is cut off.
public enum TimeAxis {
    private static let steps: [TimeInterval] = [
        1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200, 10_800, 14_400, 21_600, 43_200,
    ]
    private static let day: TimeInterval = 86_400

    public static func marks(from start: Date, to end: Date, atMost count: Int, calendar: Calendar = .current) -> [Date] {
        let length = end.timeIntervalSince(start)
        guard length > 0, count > 0 else { return [] }
        let smallest = length / Double(count)
        let midnight = calendar.startOfDay(for: start)
        let last = end.addingTimeInterval(-length * 0.08)
        if let step = steps.first(where: { $0 >= smallest }) {
            let first = (start.timeIntervalSince(midnight) / step).rounded(.up) * step
            return stride(from: first, through: last.timeIntervalSince(midnight), by: step).map(midnight.addingTimeInterval)
        }
        let days = Int((smallest / day).rounded(.up))
        let first = midnight < start ? 1 : 0
        return (0...count).compactMap { calendar.date(byAdding: .day, value: first + $0 * days, to: midnight) }.filter { $0 <= last }
    }
}
