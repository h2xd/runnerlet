import Foundation
import RunnerWire

/// What the menu bar item draws, and what it says about it. The app draws again
/// only when the groups change.
public struct MenuBarLayout: Equatable, Sendable {
    public enum Gauge: Equatable, Sendable { case cpu, memory }

    public enum Part: Equatable, Sendable {
        /// One block for each job that can run at the same time.
        case slots(busy: Int, of: Int)
        case number(Int)
        /// Fill levels in steps of `barSteps`. `back` is the dim one.
        case bar(Gauge, back: Int, front: Int)
        case percent(Gauge, Int?)
        /// How the last job of a repository ended. Nil when there is none.
        case result(JobResult?)
        case icon
        /// Takes the place of the jobs while none runs and all wait.
        case paused
        /// Something waits for the user.
        case toDo
    }

    public struct Group: Equatable, Sendable {
        public var name: String?
        public var parts: [Part]
        public var dim: Bool
    }

    public var groups: [Group]
    /// Says the same as the picture, for VoiceOver and the tooltip.
    public var words: String

    /// One runner as the menu bar sees it. `usage` is nil while it is offline.
    public struct Source: Sendable {
        public struct Reading: Sendable {
            public var busy: Int
            public var slots: Int
            public var cpu: Usage
            public var memory: Usage
            public var isPaused: Bool
            public init(busy: Int, slots: Int, cpu: Usage, memory: Usage, isPaused: Bool = false) {
                (self.busy, self.slots, self.cpu, self.memory, self.isPaused) = (busy, slots, cpu, memory, isPaused)
            }
        }
        public var name: String
        public var reading: Reading?
        public init(name: String, reading: Reading?) { (self.name, self.reading) = (name, reading) }
    }

    /// One repository as the menu bar sees it.
    public struct Mark: Sendable {
        public var name: String
        public var result: JobResult?
        public var isOnline: Bool
        public init(name: String, result: JobResult?, isOnline: Bool = true) {
            (self.name, self.result, self.isOnline) = (name, result, isOnline)
        }
    }

    /// Bars are 14 points high, which is 28 pixels.
    public static let barSteps = 28
    /// More blocks than this are too thin to count.
    public static let mostBlocks = 5

    /// `toDos` is the number of things that wait for the user.
    public init(_ sources: [Source], marks: [Mark] = [], toDos: Int = 0, style: MenuBarStyle) {
        let named = switch style.names {
        case .always: true
        case .never: false
        case .automatic: sources.count > 1
        }
        groups = sources.map { source in
            let parts = Self.parts(source.reading, style)
            return Group(
                name: named ? Self.shortName(source.name) : nil,
                parts: parts.isEmpty ? [.icon] : parts,
                dim: source.reading == nil || (style.idle == .dim && source.reading?.busy == 0))
        }
        groups += marks.map { Group(name: Self.shortName($0.name), parts: [.result($0.result)], dim: !$0.isOnline) }
        if groups.isEmpty { groups = [Group(name: nil, parts: [.icon], dim: false)] }
        let isMarked = toDos > 0 && style.marksToDos
        if isMarked { groups.append(Group(name: nil, parts: [.toDo], dim: false)) }
        let sentences = sources.map(Self.sentence) + marks.map(Self.sentence)
            + (isMarked ? [toDos == 1 ? "1 thing needs you" : "\(toDos) things need you"] : [])
        words = sentences.isEmpty ? "Runnerlet" : sentences.joined(separator: "\n")
    }

    private static func parts(_ reading: Source.Reading?, _ style: MenuBarStyle) -> [Part] {
        let isPaused = reading?.isPaused == true
        if style.idle == .icon, reading?.busy ?? 0 == 0 { return [isPaused ? .paused : .icon] }
        let (busy, slots) = (reading?.busy ?? 0, max(reading?.slots ?? 1, reading?.busy ?? 0, 1))
        var parts: [Part] = []
        switch style.jobs {
        case _ where isPaused: parts.append(.paused)
        case .slots: parts.append(slots > mostBlocks ? .number(busy) : .slots(busy: busy, of: slots))
        case .number: parts.append(.number(busy))
        case .off: break
        }
        for (gauge, meter, usage) in [(Gauge.cpu, style.cpu, reading?.cpu), (.memory, style.memory, reading?.memory)] {
            let (mac, jobs) = (usage?.mac, usage?.jobs ?? 0)
            switch (meter, style.scope) {
            case (.bar, .both): parts.append(.bar(gauge, back: steps(mac ?? 0), front: steps(jobs)))
            case (.bar, .mac): parts.append(.bar(gauge, back: 0, front: steps(mac ?? 0)))
            case (.bar, .jobs): parts.append(.bar(gauge, back: 0, front: steps(jobs)))
            case (.percent, let scope):
                let share = scope == .jobs ? usage?.jobs : mac
                parts.append(.percent(gauge, share.map { Int(($0 * 100).rounded()) }))
            case (.off, _): break
            }
        }
        return parts
    }

    private static func steps(_ share: Double) -> Int {
        share <= 0 ? 0 : max(1, Int((share * Double(barSteps)).rounded()))
    }

    /// The last word in at most four letters, such as MINI for "Mac mini".
    static func shortName(_ name: String) -> String {
        let last = name.split { !$0.isLetter && !$0.isNumber }.last ?? ""
        return last.prefix(4).uppercased()
    }

    private static func sentence(_ source: Source) -> String {
        guard let now = source.reading else { return "\(source.name): not connected" }
        let jobs = now.isPaused ? "paused" : now.busy == 0 ? "no jobs" : Format.jobs(now.busy)
        let cpu = now.cpu.mac.map { ", CPU \(Format.percent($0))" } ?? ""
        let memory = now.memory.mac.map { ", RAM \(Format.percent($0))" } ?? ""
        return "\(source.name): \(jobs)\(cpu)\(memory)"
    }

    private static func sentence(_ mark: Mark) -> String {
        guard mark.isOnline else { return "\(mark.name): not connected" }
        return switch mark.result {
        case nil: "\(mark.name): no job yet"
        case .running: "\(mark.name): running"
        case let result?: "\(mark.name): last job \(result.word.lowercased())"
        }
    }
}

extension MenuBarLayout {
    /// The Macs and the repositories that the user chose for the menu bar.
    @MainActor public init(_ links: [MachineLink], _ settings: AppSettings) {
        let shown = links.filter(\.machine.inMenuBar)
        let toDos = shown.map { $0.toDos(settings).count }.reduce(0, +)
        self.init(shown.map(Source.init), marks: Self.marks(links, settings.widgets), toDos: toDos, style: settings.menuBar)
    }

    /// The marks of the widgets that have one.
    @MainActor public static func marks(_ links: [MachineLink], _ widgets: [RepoWidget]) -> [Mark] {
        widgets.filter(\.inMenuBar).compactMap { widget in
            guard let link = links.first(where: { $0.id == widget.id.machine }), let now = link.snapshot,
                  let repo = now.repos.first(where: { $0.id == widget.id.repo }) else { return nil }
            return Mark(name: widget.name(of: repo), result: now.result(of: repo), isOnline: link.isOnline)
        }
    }
}

extension MenuBarLayout.Source {
    @MainActor public init(_ link: MachineLink) {
        let now = link.isOnline ? link.snapshot : nil
        self.init(name: link.name, reading: now.map {
            Reading(busy: $0.running.count, slots: $0.slots, cpu: $0.cpu, memory: $0.memory, isPaused: $0.activity == .paused)
        })
    }
}
