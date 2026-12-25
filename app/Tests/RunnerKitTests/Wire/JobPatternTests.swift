import Foundation
import Testing
@testable import RunnerWire

@Suite struct JobPatternTests {
    private static let job = JobNames(repo: "octo-org/api", workflow: "Nightly", job: "build (arm64)", branch: "release/2.1")

    private func answer(_ pattern: String, _ job: JobNames = job) async throws -> JobPattern.Answer {
        try await JobPattern(pattern).answers(for: [job])[0]
    }

    private func flaw(_ text: String) -> JobPattern.Flaw? {
        do throws(JobPattern.Flaw) { _ = try JobPattern.checked(text) } catch { return error }
        return nil
    }

    @Test(arguments: ["octo-org/", "night", #"\(arm64\)$"#, "^release/", "e2e|api"])
    func oneHitIsEnough(pattern: String) async throws { #expect(try await answer(pattern) == .match) }

    @Test(arguments: ["^api", "e2e", "Nightly build"])
    func eachNameIsSearchedOnItsOwn(pattern: String) async throws { #expect(try await answer(pattern) == .noMatch) }

    @Test(arguments: [
        "nightly|e2e", "^octo-org/(api|web)$", #"^release/\d+\.\d+$"#, ".*nightly.*", #"build \((arm64|x64)\)"#, "ä+", "(e2e|smoke)-(ios|mac)+",
    ])
    func whatPeopleTypeIsFine(text: String) { #expect(flaw(text) == nil) }

    @Test(arguments: ["(", "[a-", "*", #"\"#, "a{99999999}", "(?<x>"])
    func otherTextIsNoPattern(text: String) { #expect(flaw(text) == .notAnExpression) }

    /// Each of them would show a line that says something else than the
    /// pattern does, or start a new line in the log.
    @Test(arguments: ["e2e\nnightly", "e2e\r", "a\u{0}b", "\u{1B}[31me2e", "\u{202E}e2e", "e\u{200B}2e", "\u{FEFF}e2e", "a\u{2028}b", "a\u{A0}b", "a\u{E000}", "e2e\u{E0041}"])
    func everyLetterCanBeSeen(text: String) { #expect(flaw(text) == .invisibleCharacter) }

    @Test func aPatternIsShort() {
        #expect(flaw(String(repeating: "a", count: 200)) == nil)
        #expect(flaw(String(repeating: "a", count: 201)) == .tooLong)
        #expect(flaw("e" + String(repeating: "\u{301}", count: 5000)) == .tooLong, "one letter with 5000 accents")
    }

    /// The last one looks like all jobs without a deploy. But one name without
    /// it is a hit, and a job has four.
    @Test(arguments: ["e2e|", "|nightly", "(e2e)?", "x*", "$", "^", "^(?!.*deploy).*$"])
    func aSlipOfTheFingerIsNotAllJobs(text: String) { #expect(flaw(text) == .matchesEverything) }

    private static let hostile = [
        "^(a+)+$", "^(a|a)+$", "^(a|aa)+$", "(a+a+)+y", "(a?){200}a{200}b", "^(([a-z])+.)+[A-Z]([a-z])+$", "((a{0,99}){0,99}){0,99}b",
        "(((a{1,999}){1,999}){1,999}){1,999}$", "(.*)(.*)(.*)(.*)(.*)(.*)(.*)(.*)(.*)z", "(?s).*(?:.*)*(?:.*)*!!",
        "(((a?){200}){200}){200}b", "((((a??){200}){200}){200}){200}b",
    ]
    /// These are quick until a name gets long.
    private static let slyOnes = [#"(a+)\1+\1+\1+b"#, #"(a*)(\1\1\1\1\1\1)*b"#, #"(?:(?=(.*))\1?a?)*c"#, #"^(\p{Latin}+)+$"#]

    @Test(arguments: hostile)
    func aSlowPatternIsRefused(text: String) { #expect(flaw(text) == .tooSlow) }

    /// The names are free text as well, so this also has to hold for a pattern
    /// that passed the check.
    @Test(.timeLimit(.minutes(1)), arguments: hostile + slyOnes)
    func noSearchTakesLong(text: String) async throws {
        let pattern = try JobPattern(text)
        let names = [60, 255, 999].map { String(repeating: "a", count: $0) + "!" }
        let jobs = (0..<100).map { place in JobNames(repo: "!", workflow: names[place % 3], job: names[place % 3], branch: names[place % 3]) }
        let answers = await pattern.answers(for: jobs)
        #expect(answers.count == 100 && !answers.contains(.match))
        #expect(answers.last == .undecided, "the time for all of them is over")
    }

    /// What ICU says when it runs out of memory looks like no match.
    @Test func aSearchThatBreaksDownIsNoAnswer() async throws {
        #expect(try await answer("^((((a??){200}){200}){200}){200}b", JobNames(repo: "aaaa", workflow: "", job: "", branch: "")) == .undecided)
    }

    @Test func aNameWithoutAnEndIsNotSearched() async throws {
        let long = String(repeating: "a", count: JobPattern.longestName)
        #expect(try await answer("a$", JobNames(repo: "o/app", workflow: long, job: "", branch: "")) == .match)
        #expect(try await answer("a$", JobNames(repo: "o/x", workflow: long + "a", job: "", branch: "")) == .undecided)
        #expect(try await answer("a$", JobNames(repo: "o/x", workflow: long + "a", job: "", branch: "beta")) == .match, "one hit is enough")
    }

    @Test func aThousandJobsAreQuick() async throws {
        let jobs = (0..<1000).map { JobNames(repo: "octo-org/api", workflow: "CI \($0)", job: "test", branch: "feature/a-long-name-\($0)") }
        let answers = try await JobPattern.checked("nightly|e2e|^release/|7$").answers(for: jobs)
        #expect(answers.count { $0 == .match } == 100 && !answers.contains(.undecided))
    }
}
