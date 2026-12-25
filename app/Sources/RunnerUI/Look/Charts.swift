import RunnerKit
import RunnerWire
import SwiftUI

/// A small line with a soft fill, for the last half hour. Nil leaves a gap.
struct Sparkline: View {
    /// Values from 0 to 1 at places from 0 to 1.
    struct Point: Equatable { var x: Double; var y: Double? }
    var points: [Point]
    var color: Color
    /// The quieter of two lines in one picture.
    var isBackdrop = false

    var body: some View {
        ZStack {
            SmoothLine(points: points, isArea: true)
                .fill(LinearGradient(colors: [color.opacity(isBackdrop ? 0.16 : 0.4), color.opacity(0.04)], startPoint: .top, endPoint: .bottom))
            SmoothLine(points: points, isArea: false)
                .stroke(color.opacity(isBackdrop ? 0.45 : 1), style: StrokeStyle(lineWidth: isBackdrop ? 1.25 : 1.75, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

/// Goes through every point and never above or below its neighbors, so the
/// line does not show peaks that were not there.
struct SmoothLine: Shape {
    var points: [Sparkline.Point]
    var isArea: Bool

    func path(in box: CGRect) -> Path {
        var path = Path()
        for run in points.split(whereSeparator: { $0.y == nil }) where run.count > 1 {
            let places = run.map { CGPoint(x: $0.x * box.width, y: 1.5 + (1 - min($0.y ?? 0, 1)) * (box.height - 3)) }
            path.move(to: places[0])
            for (from, to) in zip(places, places.dropFirst()) {
                let middle = (from.x + to.x) / 2
                path.addCurve(to: to, control1: CGPoint(x: middle, y: from.y), control2: CGPoint(x: middle, y: to.y))
            }
            if isArea {
                path.addLine(to: CGPoint(x: places[places.count - 1].x, y: box.height))
                path.addLine(to: CGPoint(x: places[0].x, y: box.height))
                path.closeSubpath()
            }
        }
        return path
    }
}

extension Snapshot {
    /// The last half hour, placed by time.
    func sparkline(_ value: (HistoryPoint) -> Double?) -> [Sparkline.Point] {
        guard let first = history.first?.at, let last = history.last?.at, last > first else { return [] }
        let span = last.timeIntervalSince(first)
        return history.map { Sparkline.Point(x: $0.at.timeIntervalSince(first) / span, y: value($0).map { $0 / 100 }) }
    }
}

/// One piece of a strip. The stripes say "failed" without a color.
struct StripPart: View {
    var color: Color
    var isMarked = false
    var stripes = Color.sign

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 2, style: .continuous)
        shape.fill(color).overlay { if isMarked { Stripes().stroke(stripes.opacity(0.75), lineWidth: 1).clipShape(shape) } }
    }
}

struct Stripes: Shape {
    func path(in box: CGRect) -> Path {
        var path = Path()
        for x in stride(from: box.minX - box.height, to: box.maxX, by: 4) {
            path.move(to: CGPoint(x: x, y: box.maxY))
            path.addLine(to: CGPoint(x: x + box.height, y: box.minY))
        }
        return path
    }
}

/// The finished jobs of each day: failed at the top, passed below. An empty
/// day keeps a dot, so that the days stay countable.
struct DayStrip: View {
    var days: [Day]
    var height: CGFloat
    var gap: CGFloat = 4
    /// Tells which day the pointer is on.
    var onPoint: (Day?) -> Void = { _ in }
    @State private var pointed: Day.ID?
    @Environment(\.accessibilityDifferentiateWithoutColor) private var needsMarks

    var body: some View {
        let most = max(days.map(\.total).max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: gap) {
            ForEach(days) { day in
                VStack(spacing: 1.5) {
                    if day.total == 0 {
                        Capsule().fill(.quaternary).frame(height: 3)
                    } else {
                        part(day.failure, of: most, .failed, isMarked: needsMarks || Paint.shared.mode.marksFailures)
                        part(day.other, of: most, .secondary.opacity(0.45))
                        part(day.success, of: most, .passed)
                    }
                }
                .frame(maxWidth: 32).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .opacity(pointed == nil || pointed == day.id ? 1 : 0.4)
                .contentShape(.rect)
                .onHover { pointed = $0 ? day.id : (pointed == day.id ? nil : pointed) }
                .help(day.words)
                .accessibilityElement()
                .accessibilityLabel(day.words)
            }
        }
        .frame(height: height)
        .animation(.snappy(duration: 0.15), value: pointed)
        .onChange(of: pointed) { onPoint(days.first { $0.id == pointed }) }
    }

    @ViewBuilder private func part(_ count: Int, of most: Int, _ color: Color, isMarked: Bool = false) -> some View {
        if count > 0 {
            StripPart(color: color, isMarked: isMarked)
                .frame(height: max(3, (height - 3) * CGFloat(count) / CGFloat(most)))
        }
    }
}

/// The days with their dates, and what the colors mean. While the pointer is
/// on a day, its numbers take that place.
struct DayChart: View {
    var days: [Day]
    @State private var pointed: Day?
    @Environment(\.accessibilityDifferentiateWithoutColor) private var needsMarks

    var body: some View {
        VStack(spacing: 8) {
            DayStrip(days: days, height: 64) { pointed = $0 }
            HStack(spacing: 0) {
                Text(days.first?.title ?? "")
                Spacer()
                if let pointed { Text(pointed.words).foregroundStyle(.primary).monospacedDigit() } else { legend }
                Spacer()
                Text("Today")
            }
            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var legend: some View {
        HStack(spacing: 14) {
            key("Passed", .passed)
            key("Failed", .failed, isMarked: needsMarks || Paint.shared.mode.marksFailures)
            key("Stopped", .secondary.opacity(0.45))
        }
    }

    private func key(_ name: String, _ color: Color, isMarked: Bool = false) -> some View {
        HStack(spacing: 5) {
            StripPart(color: color, isMarked: isMarked).frame(width: 8, height: 8)
            Text(name)
        }
    }
}

extension Day {
    /// "Mon 14 Dec: 12 passed, 1 failed"
    var words: String {
        let counts = [(success, "passed"), (failure, "failed"), (other, "stopped")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        return "\(title): \(counts.isEmpty ? "no jobs" : counts.joined(separator: ", "))"
    }

    /// "Mon 14 Dec" for "2026-12-14"
    var title: String {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let day = Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return date }
        return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(Format.locale))
    }
}

/// How full something is. `back` is the dim level behind the bright one.
struct Meter: View {
    var usage: Usage
    var color: Color

    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.16))
                Capsule().fill(color.opacity(0.4)).frame(width: box.size.width * (usage.mac ?? 0))
                Capsule().fill(color).frame(width: box.size.width * (usage.jobs ?? 0))
            }
        }
        .frame(height: 5)
        .clipShape(.capsule)
        .animation(.smooth, value: usage)
        .accessibilityHidden(true)
    }
}
