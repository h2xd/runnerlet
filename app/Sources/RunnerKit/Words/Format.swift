import Foundation
import RunnerWire

/// How numbers and times read everywhere in the app.
public enum Format {
    public static let locale = Locale.ofTexts

    /// "45s", "3m 12s", "1h 04m"
    public static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        return switch s {
        case ..<60: "\(s)s"
        case ..<3600: "\(s / 60)m \(pad(s % 60))s"
        default: "\(s / 3600)h \(pad(s / 60 % 60))m"
        }
    }

    /// "0:45", "3:12", "1:04:09"
    public static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        let short = "\(s / 60 % 60):\(pad(s % 60))"
        return s < 3600 ? short : "\(s / 3600):\(pad(s / 60 % 60)):\(pad(s % 60))"
    }

    /// "just now", "5 min ago", "3 h ago", "yesterday", "4 days ago", "12 Mar"
    public static func ago(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let s = now.timeIntervalSince(date)
        switch s {
        case ..<60: return "just now"
        case ..<3600: return "\(Int(s / 60)) min ago"
        case ..<43_200: return "\(Int(s / 3600)) h ago"
        default: break
        }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        return switch days {
        case 0: "\(Int(s / 3600)) h ago"
        case 1: "yesterday"
        case ..<7: "\(days) days ago"
        default: date.formatted(.dateTime.day().month(.abbreviated).locale(locale))
        }
    }

    /// "3:23 PM"
    public static func time(_ date: Date) -> String { date.formatted(.dateTime.hour().minute().locale(locale)) }

    /// "3:23 PM" for a time today, else "tomorrow, 3:23 PM", "Monday, 3:23 PM"
    /// or "Dec 23, 3:23 PM"
    public static func moment(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let day: String? = switch days {
        case 0: nil
        case 1: "tomorrow"
        case 2..<7: date.formatted(.dateTime.weekday(.wide).locale(locale))
        default: date.formatted(.dateTime.day().month(.abbreviated).locale(locale))
        }
        return [day, time(date)].compactMap(\.self).joined(separator: ", ")
    }

    /// "Dec 23 at 3:23 PM"
    public static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(locale)) }

    /// "820 MB", "1.4 GB", "3 GB"
    public static func bytes(_ count: Int64) -> String {
        let mb = (Double(count) / 1_048_576).rounded()
        if mb < 1000 { return "\(Int(mb)) MB" }
        return (mb / 1024).formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + " GB"
    }

    /// "1 job", "4 jobs"
    public static func jobs(_ count: Int) -> String { count == 1 ? "1 job" : "\(count) jobs" }

    /// "1 core", "0.5 cores", "4 cores"
    public static func cores(_ count: Double) -> String {
        let number = count.formatted(.number.precision(.fractionLength(0...1)).locale(locale))
        return number == "1" ? "1 core" : "\(number) cores"
    }

    public static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    private static func pad(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
}

extension String {
    /// With hyphens that do not break a line, only for reading.
    public var inOneLine: String { replacing("-", with: "\u{2011}") }

    /// "gh-runner" for "owner/gh-runner"
    public var repoName: String { split(separator: "/").last.map(String.init) ?? self }
}
