import Foundation
import RunnerWire
import Testing

@testable import RunnerKit

private func reading(_ busy: Int, of slots: Int = 3, cpu: Usage = Usage(mac: 0.5, jobs: 0.25), memory: Usage = Usage(mac: 1, jobs: 0)) -> MenuBarLayout.Source.Reading {
    .init(busy: busy, slots: slots, cpu: cpu, memory: memory)
}

private func style(_ change: (inout MenuBarStyle) -> Void = { _ in }) -> MenuBarStyle {
    var style = MenuBarStyle()
    change(&style)
    return style
}

private func layout(_ now: MenuBarLayout.Source.Reading?, _ style: MenuBarStyle) -> MenuBarLayout.Group {
    MenuBarLayout([.init(name: "Mac mini", reading: now)], style: style).groups[0]
}

private func onlyJobs(_ jobs: MenuBarStyle.Jobs = .slots) -> MenuBarStyle {
    style { ($0.jobs, $0.cpu, $0.memory) = (jobs, .off, .off) }
}

private func onlyCPU(_ meter: MenuBarStyle.Meter, _ scope: MenuBarStyle.Scope) -> MenuBarStyle {
    style { ($0.jobs, $0.cpu, $0.memory, $0.scope) = (.off, meter, .off, scope) }
}

@Suite struct MenuBarLayoutTests {
    @Test(arguments: [
        (2, 3, MenuBarLayout.Part.slots(busy: 2, of: 3)),
        (0, 5, .slots(busy: 0, of: 5)),
        (2, 6, .number(2)),
        (4, 3, .slots(busy: 4, of: 4)),
        (6, 2, .number(6)),
        (0, 0, .slots(busy: 0, of: 1)),
    ])
    func blocksForTheSlots(busy: Int, slots: Int, part: MenuBarLayout.Part) {
        #expect(layout(reading(busy, of: slots), onlyJobs()).parts == [part])
    }

    @Test(arguments: [
        (MenuBarStyle.Scope.both, MenuBarLayout.Part.bar(.cpu, back: 14, front: 7)),
        (.jobs, .bar(.cpu, back: 0, front: 7)),
        (.mac, .bar(.cpu, back: 0, front: 14)),
    ])
    func barsOfTheScope(scope: MenuBarStyle.Scope, part: MenuBarLayout.Part) {
        #expect(layout(reading(1), onlyCPU(.bar, scope)).parts == [part])
    }

    @Test(arguments: [(MenuBarStyle.Scope.both, 50), (.jobs, 25), (.mac, 50)])
    func percentOfTheScope(scope: MenuBarStyle.Scope, percent: Int) {
        #expect(layout(reading(1), onlyCPU(.percent, scope)).parts == [.percent(.cpu, percent)])
    }

    @Test(arguments: [(0.0, 0), (0.001, 1), (0.5, 14), (1.0, 28)])
    func aLittleUseShowsOneStep(share: Double, steps: Int) {
        let now = reading(1, cpu: Usage(mac: share, jobs: 0))
        #expect(layout(now, onlyCPU(.bar, .both)).parts == [.bar(.cpu, back: steps, front: 0)])
    }

    @Test(arguments: [MenuBarStyle.Scope.both, .mac])
    func anUnknownMacReadingIsNotZero(scope: MenuBarStyle.Scope) {
        let now = reading(1, cpu: Usage(mac: nil, jobs: 0.3))
        #expect(layout(now, onlyCPU(.percent, scope)).parts == [.percent(.cpu, nil)])
    }

    @Test func offline() {
        let group = layout(nil, style { $0.memory = .percent })
        #expect(group.parts == [.slots(busy: 0, of: 1), .bar(.cpu, back: 0, front: 0), .percent(.memory, nil)])
        #expect(group.dim)
        #expect(layout(nil, style { $0.idle = .icon }).parts == [.icon])
    }

    @Test(arguments: [
        (MenuBarStyle.Idle.same, 0, false, false), (.dim, 0, true, false), (.icon, 0, false, true),
        (.dim, 1, false, false), (.icon, 1, false, false),
    ])
    func idleStyles(idle: MenuBarStyle.Idle, busy: Int, dim: Bool, icon: Bool) {
        let group = layout(reading(busy), style { $0.idle = idle })
        #expect(group.dim == dim)
        #expect((group.parts == [.icon]) == icon)
    }

    @Test func aPauseTakesThePlaceOfTheJobs() {
        var paused = reading(0)
        paused.isPaused = true
        #expect(layout(paused, onlyJobs()).parts == [.paused])
        #expect(layout(paused, onlyJobs(.off)).parts == [.paused], "it shows without the jobs too")
        #expect(layout(paused, style { $0.idle = .icon }).parts == [.paused])
        #expect(MenuBarLayout([.init(name: "Mac mini", reading: paused)], style: style()).words.hasPrefix("Mac mini: paused, CPU "))
    }

    @Test func aMarkSaysThatSomethingWaitsForTheUser() {
        let marked = MenuBarLayout([.init(name: "Mac mini", reading: reading(1))], toDos: 2, style: style())
        #expect(marked.groups.last?.parts == [.toDo] && marked.groups.count == 2)
        #expect(marked.words.hasSuffix("2 things need you"))
        #expect(MenuBarLayout([], toDos: 1, style: style()).words == "1 thing needs you")
        #expect(!MenuBarLayout([], toDos: 0, style: style()).groups.contains { $0.parts == [.toDo] })
        #expect(!MenuBarLayout([], toDos: 2, style: style { $0.marksToDos = false }).groups.contains { $0.parts == [.toDo] })
    }

    @Test func nothingChosenOrNoMacLeavesTheIcon() {
        #expect(layout(reading(1), onlyJobs(.off)).parts == [.icon])
        #expect(layout(reading(1), onlyJobs(.number)).parts == [.number(1)])
        let none = MenuBarLayout([], style: style())
        #expect(none.groups == [.init(name: nil, parts: [.icon], dim: false)])
        #expect(none.words == "Runnerlet")
    }

    @Test(arguments: [
        (MenuBarStyle.Names.automatic, 1, false), (.automatic, 2, true), (.always, 1, true), (.never, 2, false),
    ])
    func names(names: MenuBarStyle.Names, macs: Int, shown: Bool) {
        let sources = Array(repeating: MenuBarLayout.Source(name: "Mac mini", reading: nil), count: macs)
        let groups = MenuBarLayout(sources, style: style { $0.names = names }).groups
        #expect(groups.map(\.name) == Array(repeating: shown ? "MINI" : nil, count: macs))
    }

    @Test func repositoriesComeAfterTheMacs() {
        let marks = [
            MenuBarLayout.Mark(name: "acme-web", result: .failure), .init(name: "blog", result: nil),
            .init(name: "api", result: .running), .init(name: "shop", result: .success, isOnline: false),
        ]
        let look = MenuBarLayout([.init(name: "Mac mini", reading: reading(0))], marks: marks, style: style { ($0.names, $0.idle) = (.never, .icon) })
        #expect(look.groups == [
            .init(name: nil, parts: [.icon], dim: false),
            .init(name: "WEB", parts: [.result(.failure)], dim: false), .init(name: "BLOG", parts: [.result(nil)], dim: false),
            .init(name: "API", parts: [.result(.running)], dim: false), .init(name: "SHOP", parts: [.result(.success)], dim: true),
        ])
        #expect(look.words == """
            Mac mini: no jobs, CPU 50%, RAM 100%
            acme-web: last job failed
            blog: no job yet
            api: running
            shop: not connected
            """)
        #expect(MenuBarLayout([], marks: marks, style: style()).groups.count == 4, "no icon for a Mac that is not there")
    }

    @Test(arguments: [("Mac mini", "MINI"), ("Ann’s MacBook Pro", "PRO"), ("build-01", "01"), ("Studio", "STUD"), ("", "")])
    func shortNames(name: String, short: String) {
        #expect(MenuBarLayout.shortName(name) == short)
    }

    @Test func words() {
        let sources = [
            MenuBarLayout.Source(name: "A", reading: reading(0, cpu: Usage(mac: nil, jobs: 0))),
            .init(name: "B", reading: reading(1)),
            .init(name: "C", reading: reading(2)),
            .init(name: "D", reading: nil),
        ]
        #expect(MenuBarLayout(sources, style: style()).words == """
            A: no jobs, RAM 100%
            B: 1 job, CPU 50%, RAM 100%
            C: 2 jobs, CPU 50%, RAM 100%
            D: not connected
            """)
    }
}

@Suite struct FormatTests {
    @Test(arguments: [
        (-5.0, "0s"), (0, "0s"), (59.4, "59s"), (59.5, "1m 00s"), (192, "3m 12s"),
        (3599.4, "59m 59s"), (3599.5, "1h 00m"), (3840, "1h 04m"), (90_000, "25h 00m"),
    ])
    func duration(seconds: Double, text: String) { #expect(Format.duration(seconds) == text) }

    @Test(arguments: [(-1.0, "0:00"), (45.9, "0:45"), (192, "3:12"), (3599, "59:59"), (3600, "1:00:00"), (3849, "1:04:09")])
    func clock(seconds: Double, text: String) { #expect(Format.clock(seconds) == text) }

    @Test(arguments: [(0, "0 jobs"), (1, "1 job"), (4, "4 jobs")])
    func jobs(count: Int, text: String) { #expect(Format.jobs(count) == text) }

    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    private static func at(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

    @Test(arguments: [
        ("2026-03-20T12:00:30Z", "2026-03-20T12:00:00Z", "just now"),  // a clock a bit ahead
        ("2026-03-20T11:59:01Z", "2026-03-20T12:00:00Z", "just now"),
        ("2026-03-20T11:59:00Z", "2026-03-20T12:00:00Z", "1 min ago"),
        ("2026-03-20T11:00:00Z", "2026-03-20T12:00:00Z", "1 h ago"),
        ("2026-03-19T23:50:00Z", "2026-03-20T00:10:00Z", "20 min ago"),  // over midnight
        ("2026-03-19T23:00:00Z", "2026-03-20T10:59:59Z", "11 h ago"),
        ("2026-03-19T23:00:00Z", "2026-03-20T11:00:00Z", "yesterday"),  // twelve hours and another day
        ("2026-03-20T00:10:00Z", "2026-03-20T23:00:00Z", "22 h ago"),  // the same day
        ("2026-03-18T23:59:00Z", "2026-03-20T00:01:00Z", "2 days ago"),
        ("2026-03-14T12:00:00Z", "2026-03-20T12:00:00Z", "6 days ago"),
    ])
    func ago(then: String, now: String, text: String) {
        #expect(Format.ago(Self.at(then), now: Self.at(now), calendar: Self.utc) == text)
    }

    /// The date is written in the zone of the machine, so it is built there.
    @Test func aWeekAndMoreShowsTheDate() throws {
        let calendar = Calendar(identifier: .gregorian)
        let then = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 12, hour: 12)))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 19, hour: 12)))
        let text = Format.ago(then, now: now, calendar: calendar)
        #expect(text.contains("12") && text.contains("Mar") && !text.contains("2026"), "\(text)")
    }

    /// The decimal sign follows the region of the machine.
    private static let point = String(1.5.formatted(.number.locale(Format.locale)).dropFirst().prefix(1))

    @Test(arguments: [
        (Int64(0), "0 MB"), (820 << 20, "820 MB"), (999 << 20, "999 MB"), (1000 << 20, "1 GB"),
        (1434 << 20, "1.4 GB"), (3 << 30, "3 GB"), (16 << 30, "16 GB"),
    ])
    func bytes(count: Int64, text: String) {
        #expect(Format.bytes(count) == text.replacing(".", with: Self.point))
    }

    @Test
    func justUnderAThousandMegabytes() {
        #expect(Format.bytes((1000 << 20) - 1) == "1 GB")
    }

    @Test func percentAndRepoName() {
        #expect([0, 0.004, 0.005, 0.996, 1].map(Format.percent) == ["0%", "0%", "1%", "100%", "100%"])
        #expect("owner/gh-runner".repoName == "gh-runner")
        #expect("plain".repoName == "plain")
        #expect("".repoName == "")
    }
}

@Suite struct UsageTests {
    @Test(arguments: [(-0.5, 0.0), (0, 0), (0.4, 0.4), (1, 1), (7, 1)])
    func staysBetweenNoneAndAll(share: Double, clamped: Double) {
        #expect(Usage(mac: share, jobs: share) == Usage(mac: clamped, jobs: clamped))
        #expect(Usage(mac: nil, jobs: share).mac == nil)
    }

    /// The engine counts the CPU of a job in percent of one core, the Mac in
    /// percent of all of them.
    @Test func ofTheSnapshot() throws {
        var now = try snapshot()
        now.running[0].cpuPercent = 195
        now.running[1].cpuPercent = 55
        now.mac?.cpuPercent = 40
        now.mac?.memUsedPercent = 60
        #expect(now.cpu == Usage(mac: 0.4, jobs: 0.25))
        now.running[0].memUsedBytes = 3 << 30
        now.running[1].memUsedBytes = 1 << 30
        #expect(now.memory == Usage(mac: 0.6, jobs: 0.25))
        now.running[0].cpuPercent = nil
        now.mac = nil
        now.machine.cores = 0
        now.machine.memoryBytes = 0
        #expect(now.cpu == Usage(mac: nil, jobs: 0.55))
        now.running[1].cpuPercent = nil
        #expect(now.cpu.jobs == nil, "no reading is there yet")
        #expect(now.memory == Usage(mac: nil, jobs: 1))
    }

    @Test(arguments: [(0, 0, nil), (3, 1, 0.75), (0, 4, 0.0), (5, 0, 1.0)] as [(Int, Int, Double?)])
    func successRate(success: Int, failure: Int, rate: Double?) {
        let stats = JobStats(days: 14, total: 20, success: success, failure: failure, stopped: 7, other: 2, running: 1, avgSeconds: 0)
        #expect(stats.successRate == rate)
    }
}
