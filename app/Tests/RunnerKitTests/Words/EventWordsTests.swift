import Foundation
import RunnerWire
import Testing
@testable import RunnerKit

@Suite struct EventWordsTests {
    private func event(_ id: Int64 = 0, _ kind: EventKind = .vm, _ text: String) -> EventsPage.Event {
        EventsPage.Event(id: id, at: Date(timeIntervalSince1970: Double(id)), kind: kind, text: text)
    }

    @Test func readsHowAJobWent() {
        let job = "CI of octo-org/api"
        let words: [(String, JobResult)] = [
            ("started", .running), ("passed", .success), ("failed", .failure), ("was stopped", .stopped),
            ("was stopped by hand", .stopped), ("was cancelled by hand", .stopped), ("was skipped", .skipped), ("vanished", .unknown),
        ]
        for (ending, result) in words { #expect(event(1, .vm, "\(job) \(ending)").jobResult == result, "\(ending)") }
        // A build that failed is no job that failed.
        #expect(event(1, .buildFailed, "the build of node failed").jobResult == nil)
    }

    @Test func writesWholeSentences() {
        #expect(event(1, .lifecycle, "started 2.0").sentence == "The runner started, version 2.0")
        #expect(event(1, .lifecycle, "drain started").sentence == "The runner stops when its jobs are done")
        #expect(event(1, .lifecycle, "drain finished").sentence == "The last job is done, so the runner stops")
        #expect(event(1, .lifecycle, "stopped").sentence == "The runner stopped")
        #expect(event(1, .setup, "repository octo-org/api added").sentence == "Repository octo-org/api added")
    }

    /// The newest line comes first.
    @Test func showsOneLineForEachJob() {
        let events = [
            event(7, .vm, "CI of a/b started"), event(6, .vm, "CI of a/b passed"), event(5, .vm, "Lint of a/b failed"),
            event(4, .vm, "CI of a/b started"), event(3, .token, "token main added"), event(2, .vm, "Lint of a/b started"),
            event(1, .vm, "CI of a/b started"),
        ]
        // 7 still runs, and 1 has lost its end, so both stay.
        #expect(events.withoutOldStarts.map(\.id) == [7, 6, 5, 3, 1])
    }
}
