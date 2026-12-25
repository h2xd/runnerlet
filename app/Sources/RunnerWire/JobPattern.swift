import Foundation

/// What a `JobPattern` searches. All but the repository are free text from
/// whoever can push to it.
public struct JobNames: Sendable, Equatable {
    public var repo: String
    public var workflow: String
    public var job: String
    public var branch: String

    public init(repo: String, workflow: String, job: String, branch: String) {
        (self.repo, self.workflow, self.job, self.branch) = (repo, workflow, job, branch)
    }
}

extension Job {
    public var names: JobNames { JobNames(repo: repo, workflow: workflow, job: name ?? "", branch: branch) }
}

/// A regular expression that picks jobs. One hit in one of the names is
/// enough. Big and small letters are the same.
///
/// A search can take longer than anyone waits, so each one has a time limit
/// and may end without an answer. It is up to the caller to be careful then.
public struct JobPattern: Sendable {
    public static let maxLength = 200
    /// In UTF-16. GitHub has hardly a name of this length, so a longer one is
    /// not searched.
    package static let longestName = 1000
    /// In nanoseconds of processor time, so that a busy Mac changes no answer.
    private static let timeForOneName: UInt64 = 20_000_000
    private static let timeForAll: UInt64 = 200_000_000

    public enum Answer: Sendable {
        case match, noMatch
        /// The search did not get to its end.
        case undecided
    }

    /// Why a text is no pattern.
    public enum Flaw: Error, Sendable, CaseIterable {
        case tooLong, invisibleCharacter, notAnExpression, matchesEverything, tooSlow

        public var sentence: String {
            switch self {
            case .tooLong: "A pattern may have at most \(JobPattern.maxLength) characters."
            case .invisibleCharacter: "This pattern has a line break or an invisible character in it. Type it, instead of pasting it."
            case .notAnExpression: "This is not a regular expression. Is a bracket still open?"
            case .matchesEverything: "This pattern matches every job, because it also finds an empty text. Is there one | too many?"
            case .tooSlow: "This pattern can take too long to search. Leave out a + or * that repeats a group with another one in it."
            }
        }
    }

    private let expression: NSRegularExpression

    public init(_ text: String) throws(Flaw) {
        // A count of characters would let one letter carry thousands of accents.
        guard text.utf16.count <= Self.maxLength else { throw .tooLong }
        guard text.unicodeScalars.allSatisfy(\.isVisible) else { throw .invisibleCharacter }
        guard let expression = try? NSRegularExpression(pattern: text, options: .caseInsensitive) else { throw .notAnExpression }
        self.expression = expression
        guard search("", until: .max) == .noMatch else { throw .matchesEverything }
    }

    /// A pattern that is new. This also searches texts on which slow patterns
    /// show themselves.
    public static func checked(_ text: String) throws(Flaw) -> JobPattern {
        let pattern = try JobPattern(text)
        let letters = Set(text.lowercased().filter { $0.isLetter || $0.isNumber }).union(["a", "0", "-", " "])
        let end = processorTime + timeForAll
        let texts = letters.map { String(repeating: $0, count: 40) + "!" } + ["feature/a-long-name-of-many-words-for-2026-and-later!"]
        guard texts.allSatisfy({ pattern.search($0, until: end) != .undecided }) else { throw .tooSlow }
        return pattern
    }

    /// One answer for each of the jobs. When the time for all is over, the
    /// rest is undecided.
    @concurrent public func answers(for jobs: [JobNames]) async -> [Answer] {
        let end = Self.processorTime + Self.timeForAll
        return jobs.map { answer(for: $0, until: end) }
    }

    private func answer(for job: JobNames, until end: UInt64) -> Answer {
        var answer = Answer.noMatch
        for name in [job.repo, job.workflow, job.job, job.branch] {
            switch search(name, until: end) {
            case .match: return .match
            case .undecided: answer = .undecided
            case .noMatch: break
            }
        }
        return answer
    }

    private func search(_ name: String, until end: UInt64) -> Answer {
        guard name.utf16.count <= Self.longestName else { return .undecided }
        let start = Self.processorTime
        let end = min(end, start + Self.timeForOneName)
        guard start < end else { return .undecided }
        var answer = Answer.undecided
        expression.enumerateMatches(
            in: name, options: [.reportProgress, .reportCompletion], range: NSRange(name.startIndex..., in: name)
        ) { match, flags, stop in
            if match != nil {
                answer = .match
            } else if flags.contains(.completed), !flags.contains(.internalError) {
                answer = .noMatch
            }
            stop.pointee = ObjCBool(answer == .match || Self.processorTime > end)
        }
        return answer
    }

    /// Of this thread, in nanoseconds.
    private static var processorTime: UInt64 { clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) }
}

extension Unicode.Scalar {
    /// Whether a reader sees that it is there. Some that are not can also turn
    /// the text around them.
    package var isVisible: Bool {
        switch properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned: false
        case .spaceSeparator: self == " "
        default: true
        }
    }
}
