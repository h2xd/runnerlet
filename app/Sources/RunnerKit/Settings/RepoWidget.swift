import Foundation
import RunnerWire

/// A small tile that shows how one repository runs.
public struct RepoWidget: Codable, Equatable, Sendable, Identifiable {
    /// A repository of one Mac.
    public struct ID: Codable, Hashable, Sendable {
        public var machine: Machine.ID
        public var repo: RepoStatus.ID
        public init(machine: Machine.ID, repo: RepoStatus.ID) { (self.machine, self.repo) = (machine, repo) }
    }
    /// Two small ones share a row of the panel.
    public enum Size: String, Codable, CaseIterable, Sendable { case small, wide }
    public enum Figure: String, Codable, CaseIterable, Sendable { case passed, time, count, off }
    public enum Chart: String, Codable, CaseIterable, Sendable { case jobs, days, off }

    public internal(set) var id: ID
    /// Empty means the name of the repository.
    public var title = ""
    public var size = Size.small
    public var figure = Figure.passed
    public var chart = Chart.jobs
    /// Whether the menu bar item has a mark for the repository too.
    public var inMenuBar = false

    public init(_ id: ID) { self.id = id }

    public func name(of repo: RepoStatus) -> String { title.isEmpty ? repo.name.repoName : title }
}

extension RepoWidget {
    public init(from decoder: any Decoder) throws {
        let from = try decoder.container(keyedBy: CodingKeys.self)
        id = try from.decode(ID.self, forKey: .id)
        title = from.value(.title, or: title)
        size = from.value(.size, or: size)
        figure = from.value(.figure, or: figure)
        chart = from.value(.chart, or: chart)
        inMenuBar = from.value(.inMenuBar, or: inMenuBar)
    }
}

extension [RepoWidget] {
    /// The rows of the panel. A small one fills the gap that an earlier small
    /// one left, also when a wide one comes in between.
    public var rows: [[RepoWidget]] {
        var rows: [[RepoWidget]] = []
        var gap: Int?
        for widget in self {
            if widget.size == .small, let row = gap {
                rows[row].append(widget)
                gap = nil
            } else {
                rows.append([widget])
                if widget.size == .small { gap = rows.count - 1 }
            }
        }
        return rows
    }

    public func of(_ machine: Machine.ID) -> [RepoWidget] { filter { $0.id.machine == machine } }

    /// Adds small ones. Of several, the last one gets wide when its row would
    /// stay half empty.
    public mutating func add(_ ids: [RepoWidget.ID]) {
        let new = ids.filter { id in !contains { $0.id == id } }
        append(contentsOf: new.map { RepoWidget($0) })
        guard new.count > 1, let last = new.last else { return }
        if of(last.machine).rows.contains(where: { $0.map(\.id) == [last] }) { self[count - 1].size = .wide }
    }
}

extension [RepoWidget] {
    /// Without the widgets whose Mac or repository is gone. A Mac that is out
    /// of reach keeps its own.
    @MainActor public func known(to links: [MachineLink]) -> [RepoWidget] {
        filter { widget in
            guard let link = links.first(where: { $0.id == widget.id.machine }) else { return false }
            return !link.isOnline || link.snapshot?.repos.contains { $0.id == widget.id.repo } != false
        }
    }
}
