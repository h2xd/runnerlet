import Foundation

/// Why new jobs wait on a runner, and until when. Running ones go on.
public struct Pause: Codable, Sendable, Equatable {
    public enum Cause: String, Codable, Sendable { case button, hours }

    public var cause: Cause
    /// Nil until someone resumes.
    public var until: Date?
    /// The pattern of the jobs that wait. Nil when all of them do.
    public var only: String?
    /// The jobs that wait for its end.
    public var waiting: Int
    /// How many of `waiting` do not match, but would lend their VM to one
    /// that does, because both have the same label.
    public var behind: Int

    public init(cause: Cause, until: Date? = nil, only: String? = nil, waiting: Int = 0, behind: Int = 0) {
        (self.cause, self.until, self.only, self.waiting, self.behind) = (cause, until, only, waiting, behind)
    }
}

/// What a pause is about, and when one comes on its own.
public struct PauseRule: Codable, Sendable, Equatable {
    public var usesHours: Bool
    public var hours: PauseHours
    /// A `JobPattern` for the jobs that wait. Empty for all of them.
    public var pattern: String

    public init(usesHours: Bool = false, hours: PauseHours = PauseHours(), pattern: String = "") {
        (self.usesHours, self.hours, self.pattern) = (usesHours, hours, pattern)
    }
}

/// The same hours on some days of every week. They may go past midnight, and
/// with the same start and end they are the whole day.
public struct PauseHours: Codable, Sendable, Equatable {
    /// The days on which they start.
    public var days: Set<Weekday>
    /// In minutes after midnight, on the runner Mac.
    public var start: Int
    public var end: Int

    public init(days: Set<Weekday> = [.monday, .tuesday, .wednesday, .thursday, .friday], start: Int = 9 * 60, end: Int = 18 * 60) {
        (self.days, self.start, self.end) = (days, start, end)
    }
}

/// With the numbers of ISO 8601.
public enum Weekday: Int, Codable, Sendable, CaseIterable {
    case monday = 1, tuesday, wednesday, thursday, friday, saturday, sunday
}
